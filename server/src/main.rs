use anyhow::{ensure, Result};
use axum::{
    body::{to_bytes, Body},
    extract::{Request, State},
    http::{HeaderMap, Method, StatusCode as Code},
    response::{IntoResponse, Response},
    Router,
};
use futures_util::StreamExt;
use sha2::{Digest, Sha256};
use std::{
    collections::VecDeque,
    env, fs,
    path::{Path, PathBuf},
    sync::{Arc, LazyLock, Mutex},
    time::Duration,
};
use subtle::ConstantTimeEq;
use tokio::io::AsyncWriteExt;
use tokio_util::io::ReaderStream;

const LIMIT: usize = 128 << 20;
const MEDIA_LIMIT: u64 = 2 << 30;
static MEDIA: LazyLock<regex::Regex> = LazyLock::new(|| {
    let id = r"[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}";
    regex::Regex::new(&format!(r"^(?:Assets/{id}|Videos/{id}\.(?:mp4|m4v|mov))$")).unwrap()
});
type Reply = Result<Response, Code>;
const INTERNAL: Code = Code::INTERNAL_SERVER_ERROR;
const INVALID: Code = Code::UNPROCESSABLE_ENTITY;

struct Library {
    path: String,
    tag: Option<String>,
    history: VecDeque<(String, inkcore::Manifest)>,
    _lock: fs::File,
}

fn etag(data: &str) -> String {
    format!(r#""{:x}""#, Sha256::digest(data))
}

impl Library {
    fn open(root: &Path) -> Result<Self> {
        let lock = fs::OpenOptions::new()
            .create(true)
            .truncate(false)
            .write(true)
            .open(root.join("server.lock"))?;
        lock.try_lock()?;
        let path = root
            .join("inkblot-v2.db")
            .into_os_string()
            .into_string()
            .map_err(|_| anyhow::anyhow!("invalid data path"))?;
        let legacy = root.join("Library-v2.json");
        let backup = root.join("Library-v2.before-sqlite.json");
        let mut tag = inkcore::load_sync(path.clone())?;
        if tag.is_none() {
            ensure!(
                !backup.try_exists()?,
                "missing SQLite state, restore from backup"
            );
            if legacy.try_exists()? {
                let data = fs::read_to_string(&legacy)?;
                ensure!(data.len() <= LIMIT);
                let original = etag(&data);
                inkcore::save_library(path.clone(), data, Some(original.clone()))?;
                tag = Some(original);
            }
        }
        if let Some(t) = &tag {
            let (data, converted) = inkcore::load_snapshot(path.clone())?;
            ensure!(data.len() <= LIMIT);
            if legacy.try_exists()? {
                ensure!(
                    !backup.try_exists()? && etag(&fs::read_to_string(&legacy)?) == *t,
                    "conflicting snapshots"
                );
                fs::rename(legacy, backup)?;
            }
            if converted {
                let next = etag(&data);
                inkcore::save_library(path.clone(), data, Some(next.clone()))?;
                tag = Some(next);
            }
        }
        Ok(Self {
            path,
            tag,
            history: VecDeque::new(),
            _lock: lock,
        })
    }

    fn read(&self, prior: &str, delta: bool, head: bool) -> Reply {
        let tag = self.tag.as_deref().ok_or(Code::NOT_FOUND)?;
        let mut response = Response::builder()
            .header("etag", tag)
            .header("content-type", "application/json");
        if tag == prior {
            return response
                .status(304)
                .body(Body::empty())
                .map_err(|_| INTERNAL);
        }
        let mut data = inkcore::load_library(self.path.clone()).map_err(|_| INTERNAL)?;
        if delta && !head {
            if let Some((_, base)) = self.history.iter().find(|(t, _)| t == prior) {
                let patch = inkcore::delta_since(&data, base).map_err(|_| INTERNAL)?;
                if patch.len() <= LIMIT {
                    data = patch;
                }
            }
        }
        response = response.header("content-length", data.len());
        response
            .body(if head {
                Body::empty()
            } else {
                Body::from(data)
            })
            .map_err(|_| INTERNAL)
    }

    fn put(&mut self, mut data: String, expected: Option<String>, delta: bool) -> Reply {
        if expected != self.tag {
            return Err(Code::PRECONDITION_FAILED);
        }
        // Both full and delta uploads carry all folders. Saved searches are retired.
        let payload: serde_json::Value = serde_json::from_str(&data).map_err(|_| INVALID)?;
        if payload["smart"]
            .as_array()
            .is_none_or(|rows| !rows.is_empty())
            || delta != payload.get("noteOrder").is_some()
            || (delta && (!payload["noteOrder"].is_array() || self.tag.is_none()))
        {
            return Err(INVALID);
        }
        let old = if let Some(t) = &self.tag {
            let previous = inkcore::load_library(self.path.clone()).map_err(|_| INTERNAL)?;
            let prior: serde_json::Value = serde_json::from_str(&previous).map_err(|_| INTERNAL)?;
            if payload["folders"][0]["id"] != prior["folders"][0]["id"] {
                return Err(INVALID);
            }
            drop(prior);
            drop(payload);
            let hashes = inkcore::manifest(&previous).map_err(|_| INTERNAL)?;
            if delta {
                data = inkcore::apply_delta(data, previous).map_err(|_| INVALID)?;
            }
            Some((t.clone(), hashes))
        } else {
            None
        };
        if data.len() > LIMIT {
            return Err(Code::PAYLOAD_TOO_LARGE);
        }
        let tag = etag(&data);
        inkcore::save_library(self.path.clone(), data, Some(tag.clone())).map_err(|e| match e {
            inkcore::Failure::Invalid => INVALID,
            _ => INTERNAL,
        })?;
        if let Some(entry) = old {
            self.history.push_back(entry);
            if self.history.len() > 16 {
                self.history.pop_front();
            }
        }
        self.tag = Some(tag.clone());
        Ok((Code::NO_CONTENT, [("etag", tag)]).into_response())
    }
}

struct Server {
    auth: Vec<u8>,
    root: PathBuf,
    db: Mutex<Library>,
}
fn app(root: PathBuf, token: String) -> Result<Router> {
    ensure!(
        token.len() >= 32 && token.bytes().all(|v| v.is_ascii_graphic()),
        "invalid INKBLOT_TOKEN"
    );
    for name in ["Assets", "Videos"] {
        fs::create_dir_all(root.join(name))?;
    }
    let db = Mutex::new(Library::open(&root)?);
    Ok(Router::new().fallback(handle).with_state(Arc::new(Server {
        auth: format!("Bearer {token}").into_bytes(),
        root,
        db,
    })))
}

fn header<'a>(h: &'a HeaderMap, k: &str) -> &'a str {
    h.get(k).and_then(|v| v.to_str().ok()).unwrap_or("")
}

async fn handle(State(s): State<Arc<Server>>, req: Request) -> Response {
    let library = matches!(req.uri().path(), "/v2/library" | "/v2/delta");
    let mut res = match tokio::time::timeout(Duration::from_secs(1800), route(s, req)).await {
        Ok(result) => result.into_response(),
        Err(_) => Code::REQUEST_TIMEOUT.into_response(),
    };
    res.headers_mut()
        .insert("cache-control", "no-store".parse().unwrap());
    if library && res.status() != Code::UNAUTHORIZED {
        res.headers_mut()
            .insert("x-inkblot-delta", "1".parse().unwrap());
    }
    res
}

async fn route(s: Arc<Server>, req: Request) -> Reply {
    let (parts, body) = req.into_parts();
    let h = &parts.headers;
    if !bool::from(header(h, "authorization").as_bytes().ct_eq(&s.auth)) {
        return Err(Code::UNAUTHORIZED);
    }
    let path = parts.uri.path();
    if path.starts_with("/v1/") {
        return Err(Code::GONE);
    }
    let resource = path.strip_prefix("/v2/").ok_or(Code::NOT_FOUND)?;
    let delta = resource == "delta";
    let media = resource != "library" && !delta;
    if media && !MEDIA.is_match(resource) {
        return Err(Code::NOT_FOUND);
    }
    let prior = header(h, "if-none-match").to_owned();
    match parts.method {
        Method::GET | Method::HEAD => {
            let head = parts.method == Method::HEAD;
            if media {
                return get_media(s.root.join(resource), head).await;
            }
            let partial = delta || header(h, "x-inkblot-delta") == "1";
            tokio::task::spawn_blocking(move || {
                s.db.lock()
                    .map_err(|_| INTERNAL)?
                    .read(&prior, partial, head)
            })
            .await
            .map_err(|_| INTERNAL)?
        }
        Method::PUT => {
            let matching = header(h, "if-match");
            let expected = match (prior.as_str(), matching) {
                ("*", "") if !delta => None,
                ("", tag) if !media && !tag.is_empty() => Some(tag.to_string()),
                _ => return Err(Code::PRECONDITION_REQUIRED),
            };
            if media {
                return put_media(s.root.join(resource), body).await;
            }
            let bytes = to_bytes(body, LIMIT)
                .await
                .map_err(|_| Code::PAYLOAD_TOO_LARGE)?;
            let data = String::from_utf8(bytes.to_vec()).map_err(|_| INVALID)?;
            tokio::task::spawn_blocking(move || {
                s.db.lock()
                    .map_err(|_| INTERNAL)?
                    .put(data, expected, delta)
            })
            .await
            .map_err(|_| INTERNAL)?
        }
        _ => Ok((Code::METHOD_NOT_ALLOWED, [("allow", "GET, HEAD, PUT")]).into_response()),
    }
}

async fn get_media(path: PathBuf, head: bool) -> Reply {
    let file = tokio::fs::File::open(path).await.map_err(|e| {
        if e.kind() == std::io::ErrorKind::NotFound {
            Code::NOT_FOUND
        } else {
            INTERNAL
        }
    })?;
    let len = file.metadata().await.map_err(|_| INTERNAL)?.len();
    Response::builder()
        .header("content-type", "application/octet-stream")
        .header("content-length", len)
        .body(if head {
            Body::empty()
        } else {
            Body::from_stream(ReaderStream::new(file))
        })
        .map_err(|_| INTERNAL)
}

async fn put_media(path: PathBuf, body: Body) -> Reply {
    let temp =
        tempfile::NamedTempFile::new_in(path.parent().ok_or(INTERNAL)?).map_err(|_| INTERNAL)?;
    let (file, tmp) = temp.into_parts();
    let mut file = tokio::fs::File::from_std(file);
    let mut stream = body.into_data_stream();
    let mut remaining = MEDIA_LIMIT;
    while let Some(chunk) = stream.next().await {
        let chunk = chunk.map_err(|_| Code::BAD_REQUEST)?;
        remaining = remaining
            .checked_sub(chunk.len() as u64)
            .ok_or(Code::PAYLOAD_TOO_LARGE)?;
        file.write_all(&chunk).await.map_err(|_| INTERNAL)?;
    }
    file.flush().await.map_err(|_| INTERNAL)?;
    file.sync_all().await.map_err(|_| INTERNAL)?;
    tokio::fs::hard_link(&tmp, path).await.map_err(|e| {
        if e.kind() == std::io::ErrorKind::AlreadyExists {
            Code::PRECONDITION_FAILED
        } else {
            INTERNAL
        }
    })?;
    Ok(Code::NO_CONTENT.into_response())
}

#[tokio::main]
async fn main() -> Result<()> {
    let addr = env::var("INKBLOT_LISTEN").unwrap_or_else(|_| "127.0.0.1:8787".into());
    let listener = tokio::net::TcpListener::bind(&addr).await?;
    let router = app(
        env::var("INKBLOT_DATA")
            .unwrap_or_else(|_| "data".into())
            .into(),
        env::var("INKBLOT_TOKEN")?,
    )?;
    eprintln!("Inkblot listening on {addr}");
    let mut term = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate())?;
    axum::serve(listener, router)
        .with_graceful_shutdown(async move {
            term.recv().await;
        })
        .await?;
    Ok(())
}

#[cfg(test)]
mod tests;
