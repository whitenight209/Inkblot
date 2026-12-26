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
