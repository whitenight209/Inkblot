use super::*;
use tower::ServiceExt;

const TOKEN: &str = "01234567890123456789012345678901";
const ID: &str = "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA";
const DB: &str = r#"{"version":2,"folders":[{"id":"AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA","name":"메모"}],"smart":[],"notes":[]}"#;
const LIB: &str = "/v2/library";
async fn call(
    app: &Router,
    method: &str,
    path: &str,
    tag: &str,
    body: &str,
    want: u16,
) -> (String, String) {
    let mut req = Request::builder()
        .method(method)
        .uri(path)
        .header("authorization", format!("Bearer {TOKEN}"));
    if !tag.is_empty() {
        req = req.header(
            if method == "GET" || tag == "*" {
                "if-none-match"
            } else {
                "if-match"
            },
            tag,
        );
    }
    let res = app
        .clone()
        .oneshot(req.body(Body::from(body.to_owned())).unwrap())
        .await
        .unwrap();
    assert_eq!(res.status(), want, "{method} {path}");
    let tag = header(res.headers(), "etag").to_string();
    let bytes = to_bytes(res.into_body(), LIMIT).await.unwrap();
    (tag, String::from_utf8(bytes.to_vec()).unwrap())
}
#[tokio::test]
async fn sync_and_media() {
    let dir = tempfile::tempdir().unwrap();
    let start = || app(dir.path().into(), TOKEN.into()).unwrap();
    let s = start();
    let req = Request::builder().uri(LIB).body(Body::empty()).unwrap();
    assert_eq!(s.clone().oneshot(req).await.unwrap().status(), 401);
    call(&s, "GET", "/v1/library", "", "", 410).await;
    call(&s, "PUT", "/v1/library", "*", DB, 410).await;
    call(&s, "PUT", LIB, "*", &DB.replace(":2", ":1"), 422).await;
    call(&s, "HEAD", LIB, "", "", 404).await;
    call(&s, "PUT", LIB, "", DB, 428).await;
    let (tag, _) = call(&s, "PUT", LIB, "*", DB, 204).await;
    call(&s, "PUT", LIB, "*", DB, 412).await;
    call(&s, "GET", LIB, &tag, "", 304).await;
    call(&s, "PUT", LIB, &tag, "{}", 422).await;
    let next = DB.replace("메모", "new");
    let (t, _) = call(&s, "PUT", LIB, &tag, &next, 204).await;
    call(&s, "PUT", LIB, &tag, DB, 412).await;
    let asset = format!("/v2/Assets/{ID}");
    call(&s, "PUT", &asset, "*", "data", 204).await;
    call(&s, "PUT", &asset, "*", "different", 412).await;
    call(&s, "PUT", "/v2/Assets/../Library-v2.json", "*", "bad", 404).await;
    drop(s);
    let s = start();
    let (current, body) = call(&s, "GET", LIB, &tag, "", 200).await;
    assert_eq!(current, t);
    assert!(body.contains("new"));
    assert_eq!(call(&s, "GET", &asset, "", "", 200).await.1, "data");
}

#[tokio::test]
async fn migration_and_delta() {
    let dir = tempfile::tempdir().unwrap();
    let mut db: serde_json::Value = serde_json::from_str(DB).unwrap();
    let note = serde_json::json!({"id":"BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB","folder":ID,"pinned":false,"created":0,"updated":1,"attachments":[],"document":{"type":"doc","content":[{"type":"paragraph"}]}});
    db["notes"] = serde_json::json!([note]);
    let original = serde_json::to_string_pretty(&db).unwrap();
    fs::write(dir.path().join("Library-v2.json"), &original).unwrap();
    let s = app(dir.path().into(), TOKEN.into()).unwrap();
    let tag = etag(&original);
    call(&s, "GET", LIB, &tag, "", 304).await;
    assert_eq!(
        fs::read_to_string(dir.path().join("Library-v2.before-sqlite.json")).unwrap(),
        original
    );
    let delta = "/v2/delta";
    db["folders"][0]["name"] = "changed".into();
    let patch = inkcore::make_delta(db.to_string(), original.clone()).unwrap();
    call(&s, "PUT", delta, &tag, DB, 422).await;
    let (t, _) = call(&s, "PUT", delta, &tag, &patch, 204).await;
    call(&s, "PUT", delta, &tag, &patch, 412).await;
    let (_, data) = call(&s, "GET", delta, &tag, "", 200).await;
    assert_eq!(data, patch);
    let mut invalid = db.clone();
    invalid["notes"][0]["document"]["content"][0]["type"] = "bad".into();
    call(&s, "PUT", LIB, &t, &invalid.to_string(), 422).await;
    let delete = inkcore::make_delta(DB.into(), db.to_string()).unwrap();
    call(&s, "PUT", delta, &t, &delete, 204).await;
    let (_, data) = call(&s, "GET", delta, &t, "", 200).await;
    assert_eq!(data, delete);
}

#[tokio::test]
async fn folders_accept_notes_in_full_and_delta_uploads() {
    use serde_json::{json, Value};
    let dir = tempfile::tempdir().unwrap();
    let s = app(dir.path().into(), TOKEN.into()).unwrap();
    let mut db: Value = serde_json::from_str(DB).unwrap();
    let parent = "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB";
    let child = "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC";
    db["folders"]
        .as_array_mut()
        .unwrap()
        .push(json!({"id":parent,"name":"업무"}));
    let (tag, _) = call(&s, "PUT", LIB, "*", &db.to_string(), 204).await;
    let mut next = db.clone();
    next["folders"]
        .as_array_mut()
        .unwrap()
        .push(json!({"id":child,"name":"기록","parent":parent}));
    next["notes"] = json!([{"id":"DDDDDDDD-DDDD-DDDD-DDDD-DDDDDDDDDDDD","folder":child,
        "pinned":false,"created":0,"updated":1,"attachments":[],"document":{"type":"doc","content":[{"type":"paragraph"}]}}]);
    let patch = inkcore::make_delta(next.to_string(), db.to_string()).unwrap();
    let (last, _) = call(&s, "PUT", "/v2/delta", &tag, &patch, 204).await;
    let mut bad = next.clone();
    bad["folders"][0]["id"] = json!("EEEEEEEE-EEEE-EEEE-EEEE-EEEEEEEEEEEE");
    call(&s, "PUT", LIB, &last, &bad.to_string(), 422).await;
    bad = next.clone();
    bad["folders"][1]["parent"] = json!(child);
    call(&s, "PUT", LIB, &last, &bad.to_string(), 422).await;
    bad = next.clone();
    bad["smart"] =
        json!([{"id":"EEEEEEEE-EEEE-EEEE-EEEE-EEEEEEEEEEEE","name":"폐기","query":"#tag"}]);
    call(&s, "PUT", LIB, &last, &bad.to_string(), 422).await;
    let patch = inkcore::make_delta(bad.to_string(), next.to_string()).unwrap();
    call(&s, "PUT", "/v2/delta", &last, &patch, 422).await;
    drop(s);
    let reopened = app(dir.path().into(), TOKEN.into()).unwrap();
    let (saved, body) = call(&reopened, "GET", LIB, "", "", 200).await;
    assert_eq!(saved, last);
    assert_eq!(serde_json::from_str::<Value>(&body).unwrap(), next);
}

#[tokio::test]
async fn converts_saved_searches_once_without_moving_notes() {
    use serde_json::{json, Value};
    let dir = tempfile::tempdir().unwrap();
    let mut old: Value = serde_json::from_str(DB).unwrap();
    let id = "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC";
    old["smart"] = json!([{"id":id, "name":"기록", "query":"#업무","conditions":["고정됨"]}]);
    old["notes"] = json!([{"id":"BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB","folder":ID,"pinned":true,
        "created":0,"updated":1,"attachments":[],"document":{"type":"doc","content":[{"type":"paragraph"}]}}]);
    let old_tag = etag(&old.to_string());
    inkcore::save_library(
        dir.path()
            .join("inkblot-v2.db")
            .to_str()
            .unwrap()
            .to_owned(),
        old.to_string(),
        Some(old_tag.clone()),
    )
    .unwrap();
    let s = app(dir.path().into(), TOKEN.into()).unwrap();
    let (tag, body) = call(&s, "GET", LIB, &old_tag, "", 200).await;
    assert_ne!(tag, old_tag);
    let db: Value = serde_json::from_str(&body).unwrap();
    assert_eq!(db["folders"][1], json!({"id":id,"name":"기록"}));
    assert_eq!(db["smart"], json!([]));
    assert_eq!(db["notes"], old["notes"]);
    call(&s, "PUT", LIB, &old_tag, &old.to_string(), 412).await;
    drop(s);
    let s = app(dir.path().into(), TOKEN.into()).unwrap();
    call(&s, "GET", LIB, &tag, "", 304).await;
}
