use super::*;
use std::{fs::File, io::Read, sync::LazyLock, time::Duration};
use ureq::{Agent, AgentBuilder, Request, Response};

static HTTP: LazyLock<Agent> = LazyLock::new(|| {
    AgentBuilder::new()
        .redirects(0)
        .timeout_connect(Duration::from_secs(10))
        .timeout_read(Duration::from_secs(45))
        .timeout_write(Duration::from_secs(45))
        .build()
});

#[uniffi::export]
pub fn valid_server(endpoint: String, token: String) -> bool {
    let Ok(url) = url::Url::parse(&endpoint) else {
        return false;
    };
    url.host().is_some()
        && url.username().is_empty()
        && url.password().is_none()
        && url.query().is_none()
        && url.fragment().is_none()
        && (url.scheme() == "https"
            || (url.scheme() == "http"
                && matches!(url.host_str(), Some("127.0.0.1" | "localhost"))))
        && token.len() >= 32
        && token.bytes().all(|b| (33..=126).contains(&b))
}
struct Client {
    root: String,
    auth: String,
}
impl Client {
    fn new(endpoint: String, token: String) -> Result<Self> {
        if !valid_server(endpoint.clone(), token.clone()) {
            return Err(Failure::Invalid);
        }
        Ok(Self {
            root: format!("{}/v1/", endpoint.trim_end_matches('/')),
            auth: format!("Bearer {token}"),
        })
    }
    fn req(&self, method: &str, path: &str) -> Request {
        HTTP.request(method, &format!("{}{path}", self.root))
            .set("Authorization", &self.auth)
    }
    fn empty(&self) -> Result<()> {
        let check = HTTP
            .head(&format!("{}library", self.root))
            .timeout(Duration::from_secs(10));
        response(check.call(), &[401])?;
        Ok(())
    }
}
fn response(r: std::result::Result<Response, ureq::Error>, allowed: &[u16]) -> Result<Response> {
    let res = match r {
        Ok(r) | Err(ureq::Error::Status(_, r)) => r,
        Err(_) => return Err(Failure::Network),
    };
    if !allowed.contains(&res.status()) {
        return Err(Failure::Http {
            status: res.status(),
        });
    }
    Ok(res)
}
fn tag(r: &Response) -> Result<String> {
    r.header("ETag")
        .filter(|v| !v.is_empty())
        .map(str::to_owned)
        .ok_or(Failure::Invalid)
}
fn check_tag(t: &str) -> Result<()> {
    if t.is_empty() || t.len() > 256 || !t.bytes().all(|b| (33..=126).contains(&b)) || t == "*" {
        return Err(Failure::Invalid);
    }
    Ok(())
}
#[uniffi::export]
pub fn probe_server(endpoint: String, token: String) -> Result<()> {
    let c = Client::new(endpoint, token)?;
    let r = response(
        c.req("HEAD", "library")
            .timeout(Duration::from_secs(10))
            .call(),
        &[200, 404],
    )?;
    if r.status() == 404 {
        return c.empty();
    }
    tag(&r)?;
    Ok(())
}
#[derive(uniffi::Record)]
pub struct LibraryReply {
    pub status: u16,
    pub etag: String,
    pub data: String,
}
#[uniffi::export]
pub fn pull_notes(
    endpoint: String,
    token: String,
    prior: Option<String>,
    base: Option<String>,
) -> Result<LibraryReply> {
    let c = Client::new(endpoint, token)?;
    let mut req = c.req("GET", "library");
    if let Some(t) = &prior {
        check_tag(t)?;
        req = req.set("If-None-Match", t).set("X-Inkblot-Delta", "1");
    }
    let r = response(
        req.call(),
        if prior.is_some() {
            &[200, 304]
        } else {
            &[200, 404]
        },
    )?;
    let status = r.status();
    if status == 404 {
        c.empty()?
    }
    if status != 200 {
        return Ok(LibraryReply {
            status,
            etag: String::new(),
            data: String::new(),
        });
    }
    let etag = tag(&r)?;
    let mut input = String::new();
    const LIMIT: u64 = 128 * 1024 * 1024;
    r.into_reader()
        .take(LIMIT + 1)
        .read_to_string(&mut input)
        .map_err(|_| Failure::Network)?;
    if input.len() as u64 > LIMIT {
        return Err(Failure::Invalid);
    }
    let payload = sync::decode_wire(input)?;
    let data = if let Some(prev) = base {
        sync::apply_delta(payload, prev)?
    } else {
        validate(&parse(&payload)?)?;
        payload
    };
    Ok(LibraryReply { status, etag, data })
}
#[uniffi::export]
pub fn push_notes(
    endpoint: String,
    token: String,
    library: String,
    prior: Option<String>,
    base: Option<String>,
) -> Result<String> {
    let c = Client::new(endpoint, token)?;
    validate(&parse(&library)?)?;
    let put = |path: &str| c.req("PUT", path).set("Content-Type", "application/json");
    let res = match (prior, base) {
        (Some(t), Some(b)) => {
            check_tag(&t)?;
            let payload = sync::encode_wire(sync::make_delta(library.clone(), b)?)?;
            let r = response(
                put("delta")
                    .set("If-Match", &t)
                    .send_bytes(payload.as_bytes()),
                &[204, 404, 405, 413],
            )?;
            if r.status() == 204 {
                r
            } else {
                response(
                    put("library")
                        .set("If-Match", &t)
                        .send_bytes(library.as_bytes()),
                    &[204],
                )?
            }
        }
        (None, None) => response(
            put("library")
                .set("If-None-Match", "*")
                .send_bytes(sync::encode_wire(library)?.as_bytes()),
            &[204],
        )?,
        _ => return Err(Failure::Invalid),
    };
    tag(&res)
}
#[uniffi::export]
pub fn transfer_media(
    endpoint: String,
    token: String,
    resource: String,
    path: String,
    upload: bool,
) -> Result<()> {
    let c = Client::new(endpoint, token)?;
    let Some((dir, name)) = resource.split_once('/') else {
        return Err(Failure::Invalid);
    };
    let key = match dir {
        "Assets" => name,
        "Videos" => match name.rsplit_once('.') {
            Some((key, "mov" | "mp4" | "m4v")) => key,
            _ => return Err(Failure::Invalid),
        },
        _ => return Err(Failure::Invalid),
    };
    if key.len() != 36 || Uuid::parse_str(key).is_err() {
        return Err(Failure::Invalid);
    }
    const MAX: u64 = 2 << 30;
    if upload {
        if response(c.req("HEAD", &resource).call(), &[200, 404])?.status() == 404 {
            let file = File::open(path).map_err(|_| Failure::Invalid)?;
            let size = file.metadata().map_err(|_| Failure::Invalid)?.len();
            if size > MAX {
                return Err(Failure::Invalid);
            }
            response(
                c.req("PUT", &resource)
                    .set("If-None-Match", "*")
                    .set("Content-Length", &size.to_string())
                    .send(file),
                &[204, 412],
            )?;
        }
    } else {
        let r = response(c.req("GET", &resource).call(), &[200])?;
        let size = r
            .header("Content-Length")
            .and_then(|v| v.parse::<u64>().ok());
        let mut file = File::create_new(&path).map_err(|_| Failure::Invalid)?;
        let bytes = std::io::copy(&mut r.into_reader().take(MAX + 1), &mut file);
        if !matches!(bytes,Ok(n) if n<=MAX&&size.is_none_or(|s|s==n)) || file.sync_all().is_err() {
            let _ = std::fs::remove_file(path);
            return Err(Failure::Network);
        }
    }
    Ok(())
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn tls_probe() {
        if let (Ok(endpoint), Ok(token)) = (
            std::env::var("INK_TEST_ENDPOINT"),
            std::env::var("INK_TEST_TOKEN"),
        ) {
            probe_server(endpoint, token).unwrap()
        }
    }
}
