use rusqlite::{params, Connection, OptionalExtension};
use serde_json::{json, Value as V};
use std::collections::{HashMap, HashSet};
use uuid::Uuid;
uniffi::setup_scaffolding!();
mod document;
mod model;
mod store;
mod sync;
#[cfg(feature = "syntax")]
mod syntax;
mod tags;
mod tasks;
mod transport;
mod tree;

pub use model::edit_selection;
pub use store::{load_library, load_snapshot, load_sync, save_library};
pub use sync::{apply_delta, delta_since, make_delta, manifest, Manifest};

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum Failure {
    #[error("HTTP {status}")]
    Http { status: u16 },
    #[error("Sync transport failed")]
    Network,
    #[error("Invalid Inkblot library or document")]
    Invalid,
    #[error("SQLite: {detail}")]
    Database { detail: String },
}
impl From<serde_json::Error> for Failure {
    fn from(_: serde_json::Error) -> Self {
        Self::Invalid
    }
}
impl From<rusqlite::Error> for Failure {
    fn from(e: rusqlite::Error) -> Self {
        Self::Database {
            detail: e.to_string(),
        }
    }
}
type Result<T> = std::result::Result<T, Failure>;
fn array(v: &V) -> Result<&Vec<V>> {
    v.as_array().ok_or(Failure::Invalid)
}
fn string(v: &V) -> Result<&str> {
    v.as_str().ok_or(Failure::Invalid)
}
fn parse(s: &str) -> Result<V> {
    Ok(serde_json::from_str(s)?)
}
fn id(v: &V) -> Result<&str> {
    let s = string(&v["id"])?;
    if s.len() != 36 {
        return Err(Failure::Invalid);
    }
    Uuid::parse_str(s).map_err(|_| Failure::Invalid)?;
    Ok(s)
}
fn new_id() -> String {
    Uuid::new_v4().to_string().to_uppercase()
}
// Previous v2 clients stored saved searches separately. Their results never
// owned any notes. Keep the IDs and names without moving or copying matches.
// The empty array remains in v2 so old readers can open the same library.
fn convert_folders(db: &mut V) -> Result<bool> {
    if array(&db["smart"])?.is_empty() {
        return Ok(false);
    }
    validate(db)?;
    let saved = db["smart"].take();
    db["smart"] = json!([]);
    let folders = db["folders"].as_array_mut().ok_or(Failure::Invalid)?;
    for rule in array(&saved)? {
        folders.push(json!({"id":rule["id"], "name":rule["name"]}));
    }
    Ok(true)
}

fn validate(db: &V) -> Result<()> {
    if db["version"] != 2
        || db["folders"][0]["parent"] != V::Null
        || array(&db["folders"])?.is_empty()
    {
        return Err(Failure::Invalid);
    }
    let mut seen = HashSet::new();
    for key in ["folders", "smart", "notes"] {
        for item in array(&db[key])? {
            if (key != "notes" && !item["name"].is_string())
                || (key == "smart" && !item["query"].is_string())
                || (key == "folders" && !item["parent"].is_null() && !item["parent"].is_string())
                || !seen.insert(id(item)?.to_uppercase())
            {
                return Err(Failure::Invalid);
            }
        }
    }
    let parents: HashMap<_, _> = array(&db["folders"])?
        .iter()
        .map(|f| (f["id"].as_str().unwrap(), f["parent"].as_str()))
        .collect();
    for f in parents.keys() {
        let mut cur = Some(*f);
        let mut visited = HashSet::new();
        while let Some(k) = cur {
            if !visited.insert(k) {
                return Err(Failure::Invalid);
            }
            cur = *parents.get(k).ok_or(Failure::Invalid)?;
        }
    }
    for n in array(&db["notes"])? {
        if !parents.contains_key(string(&n["folder"])?)
            || !n["pinned"].is_boolean()
            || !n["updated"].is_number()
            || !n["created"].is_number()
        {
            return Err(Failure::Invalid);
        }
        if n.get("body").is_some() {
            return Err(Failure::Invalid);
        }
        tree::check(&n["document"])?;
        array(&n["attachments"])?;
    }
    Ok(())
}
#[uniffi::export]
pub fn markdown_document(source: String) -> String {
    document::encode(&source).to_string()
}
#[uniffi::export]
pub fn document_markdown(document: String) -> Result<String> {
    document::decode(&parse(&document)?)
}
#[uniffi::export]
pub fn markdown_html(source: String) -> String {
    use pulldown_cmark::{html, Options, Parser};
    let mut out = String::new();
    html::push_html(
        &mut out,
        Parser::new_ext(
            &source,
            Options::ENABLE_TABLES | Options::ENABLE_TASKLISTS | Options::ENABLE_STRIKETHROUGH,
        ),
    );
    ammonia::clean(&out)
}
#[uniffi::export]
pub fn html_markdown(source: String) -> Result<String> {
    htmd::convert(&source).map_err(|_| Failure::Invalid)
}

#[cfg(test)]
mod tests {
    use super::*;
    use store::*;
    use sync::*;
    fn library() -> V {
        let home = new_id();
        json!({"version":2,"folders":[{"id":home,"name":"메모"}],"smart":[],"notes":[
 {"id":new_id(),"folder":home,"document":document::encode("한글 🌱"),"attachments":[],"created":1,"updated":2,"pinned":false},
 {"id":new_id(),"folder":home,"document":document::encode("고정"),"attachments":[],"created":1,"updated":2,"pinned":true}]})
    }
    #[test]
    fn rich_round_trip() {
        for src in [
            "",
            "\r\n\n",
            "# 제목\n- [x] 완료\n**bold** <u>U</u> ~~s~~ *i* [a](https://a)",
            "1. item\n- bullet\n> quote",
            "| 가 | 나 |\n| --- | --- |\n|   | 2 |\n",
            ":::inkblot-block {\"title\":\"한글\"}",
            "\x60\x60\x60rs\n# hi\n\x60\x60\x60\n",
        ] {
            assert_eq!(document::decode(&document::encode(src)).unwrap(), src);
        }
        assert!(
            document_markdown(r#"{"type":"doc","content":[{"type":"unsupported"}]}"#.into())
                .is_err()
        );
        assert!(!markdown_html("<script>danger()</script>".into()).contains("script"));
    }
    #[test]
    fn db_and_blob() {
        use base64::{engine::general_purpose::STANDARD, Engine};
        let root = std::env::temp_dir().join(new_id());
        std::fs::create_dir(&root).unwrap();
        let path = root.join("inkblot.db").to_str().unwrap().to_string();
        let mut db = library();
        db["notes"][0]["attachments"] =
            json!([{"id":new_id(),"name":"../test","data":STANDARD.encode(vec![22u8;70000])}]);
        save_library(path.clone(), db.to_string(), Some("sync".into())).unwrap();
        assert_eq!(parse(&load_library(path.clone()).unwrap()).unwrap(), db);
        assert_eq!(load_sync(path.clone()).unwrap().unwrap(), "sync");
        assert_eq!(search_notes(path.clone(), "한글".into()).unwrap().len(), 1);
        let mut bad = db.clone();
        bad["notes"][1]["attachments"] = json!([{}]);
        bad["notes"][0]["document"] = document::encode("failed");
        assert!(save_library(path.clone(), bad.to_string(), None).is_err());
        assert_eq!(parse(&load_library(path.clone()).unwrap()).unwrap(), db);
        db["notes"] = json!([]);
        save_library(path.clone(), db.to_string(), None).unwrap();
        assert!(search_notes(path, "한글".into()).unwrap().is_empty());
        std::fs::remove_dir_all(root).unwrap();
    }
    #[test]
    fn sync_and_delete() {
        let a = library();
        let mut b = a.clone();
        b["notes"][0]["document"] = document::encode("수정");
        let data = make_delta(b.to_string(), a.to_string()).unwrap();
        assert!(!data.contains("고정"));
        assert_eq!(
            parse(&apply_delta(data, a.to_string()).unwrap()).unwrap(),
            b
        );
        b["notes"] = json!([]);
        assert_eq!(
            parse(
                &apply_delta(
                    make_delta(b.to_string(), a.to_string()).unwrap(),
                    a.to_string()
                )
                .unwrap()
            )
            .unwrap(),
            b
        );
    }
}
