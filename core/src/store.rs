use super::*;
use sha2::{Digest, Sha256};
fn open(path: &str) -> Result<Connection> {
    let db = Connection::open(path)?;
    db.busy_timeout(std::time::Duration::from_secs(5))?;
    db.execute_batch(
        "PRAGMA recursive_triggers=ON; PRAGMA foreign_keys=ON; PRAGMA synchronous=FULL;",
    )?;
    match db.query_row("PRAGMA user_version", [], |r| r.get::<_, i64>(0))? {
        0 => db.execute_batch(include_str!("schema.sql"))?,
        2 => (),
        _ => return Err(Failure::Invalid),
    }
    Ok(db)
}
fn read(c: &Connection) -> Result<V> {
    let mut db = parse(&c.query_row(
        "SELECT data FROM metadata WHERE key='library'",
        [],
        |r| r.get::<_, String>(0),
    )?)?;
    for (key,query) in [
 ("folders","SELECT data,NULL FROM folders ORDER BY position"),
 ("smart","SELECT data,NULL FROM smart_folders ORDER BY position"),
 ("notes","SELECT n.data,d.doc FROM notes n LEFT JOIN documents d ON n.id=d.id ORDER BY n.position")]{
  let mut items=vec![];
  let mut st=c.prepare(query)?; let mut rows=st.query([])?;
  while let Some(r)=rows.next()?{
   let mut value=parse(&r.get::<_,String>(0)?)?;
   if key=="notes"{
    restore(c,&mut value)?;
    let doc=parse(&r.get::<_,String>(1)?)?;
    value["document"]=doc;
   }
   items.push(value)
  }
  db[key]=V::Array(items);
 }
    validate(&db)?;
    Ok(db)
}
#[uniffi::export]
pub fn load_library(path: String) -> Result<String> {
    Ok(load_snapshot(path)?.0)
}

// The server persists a converted snapshot with its new ETag atomically.
pub fn load_snapshot(path: String) -> Result<(String, bool)> {
    let mut db = open(&path)?;
    let tx = db.transaction()?;
    let mut library = read(&tx)?;
    let converted = convert_folders(&mut library)?;
    Ok((library.to_string(), converted))
}
#[uniffi::export]
pub fn load_sync(path: String) -> Result<Option<String>> {
    Ok(open(&path)?
        .query_row("SELECT data FROM metadata WHERE key='sync'", [], |r| {
            r.get(0)
        })
        .optional()?)
}
#[uniffi::export]
pub fn save_sync(path: String, state: String) -> Result<()> {
    let db = open(&path)?;
    db.execute("INSERT OR REPLACE INTO metadata VALUES('sync',?)", [state])?;
    Ok(())
}
#[uniffi::export]
pub fn save_library(path: String, library: String, state: Option<String>) -> Result<()> {
    let mut lib = parse(&library)?;
    validate(&lib)?;
    let mut c = open(&path)?;
    let tx = c.transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
    let first = tx.query_row(
        "SELECT count(*) FROM metadata WHERE key='library'",
        [],
        |r| r.get::<_, i64>(0),
    )? == 0;
    for (key, table) in [("folders", "folders"), ("smart", "smart_folders")] {
        tx.execute(&format!("DELETE FROM {table}"), [])?;
        for (pos, item) in array(&lib[key])?.iter().enumerate() {
            tx.execute(
                &format!("INSERT INTO {table} VALUES(?,?,?)"),
                params![id(item)?, pos, item.to_string()],
            )?;
        }
    }
    let mut old = HashMap::<String, Vec<u8>>::new();
    {
        let mut st = tx.prepare("SELECT id,digest FROM notes")?;
        for r in st.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))? {
            let (k, v) = r?;
            old.insert(k, v);
        }
    }
    for (pos, n) in array(&lib["notes"])?.iter().enumerate() {
        let key = id(n)?;
        let digest = Sha256::digest(n.to_string()).to_vec();
        if old.remove(key).as_ref() == Some(&digest) {
            tx.execute(
                "UPDATE notes SET position=? WHERE id=? AND position<>?",
                params![pos, key, pos],
            )?;
            continue;
        }
        let mut meta = n.clone();
        externalize(&tx, &mut meta)?;
        let doc = meta
            .as_object_mut()
            .unwrap()
            .remove("document")
            .ok_or(Failure::Invalid)?;
        let mut body = tree::plain(&doc)?;
        // Append metadata to the index only. Never mutate the stored document.
        if let Some(tags) = n["assignedTags"].as_array() {
            for tag in tags {
                body.push_str("\n#");
                body.push_str(string(tag)?);
            }
        }
        tx.execute(
            "INSERT OR REPLACE INTO notes VALUES(?,?,?,?)",
            params![key, pos, meta.to_string(), digest],
        )?;
        tx.execute(
            "INSERT INTO documents VALUES(?,?)",
            params![key, doc.to_string()],
        )?;
        tx.execute("INSERT INTO notes_fts VALUES(?,?)", params![key, body])?;
        for tag in body
            .split_whitespace()
            .filter_map(|x| x.strip_prefix('#'))
            .filter(|x| {
                !x.is_empty()
                    && x.chars()
                        .all(|c| c.is_alphanumeric() || c == '-' || c == '_')
            })
        {
            tx.execute("INSERT OR IGNORE INTO tags VALUES(?,?)", params![key, tag])?;
        }
        for a in array(&n["attachments"])? {
            tx.execute(
                "INSERT INTO attachments VALUES(?,?)",
                params![key, string(&a["id"])?],
            )?;
        }
        tx.execute(
            "INSERT INTO change_log(note,action) VALUES(?,'save')",
            [key],
        )?;
    }
    for key in old.keys() {
        tx.execute("DELETE FROM notes WHERE id=?", [key])?;
        tx.execute(
            "INSERT INTO change_log(note,action) VALUES(?,'delete')",
            [key],
        )?;
    }
    let expected = first.then(|| lib.clone());
    for key in ["notes", "folders", "smart"] {
        lib.as_object_mut().unwrap().remove(key);
    }
    tx.execute(
        "INSERT OR REPLACE INTO metadata VALUES('library',?)",
        [lib.to_string()],
    )?;
    if let Some(s) = state {
        tx.execute("INSERT OR REPLACE INTO metadata VALUES('sync',?)", [s])?;
    }
    if let Some(before) = expected {
        if read(&tx)? != before {
            return Err(Failure::Invalid);
        }
    }
    tx.commit()?;
    Ok(())
}
#[uniffi::export]
pub fn search_notes(path: String, query: String) -> Result<Vec<String>> {
    let db = open(&path)?;
    let q = query
        .split_whitespace()
        .map(|s| format!("\"{}\"", s.replace('"', "\"\"")))
        .collect::<Vec<_>>()
        .join(" AND ");
    if q.is_empty() {
        return Ok(vec![]);
    }
    let mut st = db.prepare("SELECT id FROM notes_fts WHERE notes_fts MATCH ? ORDER BY rank")?;
    let items = st
        .query_map([q], |r| r.get(0))?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(items)
}

// The directory belongs to this device. No filenames from synced notes are used.
fn blobs(c: &Connection) -> Result<std::path::PathBuf> {
    let path = std::path::Path::new(c.path().ok_or(Failure::Invalid)?);
    Ok(path.parent().ok_or(Failure::Invalid)?.join("InkblotBlobs"))
}
fn io(e: std::io::Error) -> Failure {
    Failure::Database {
        detail: e.to_string(),
    }
}
fn externalize(c: &Connection, meta: &mut V) -> Result<()> {
    use base64::{engine::general_purpose::STANDARD, Engine};
    use std::io::Write;
    for a in meta["attachments"].as_array_mut().ok_or(Failure::Invalid)? {
        let Some(encoded) = a["data"].as_str() else {
            return Err(Failure::Invalid);
        };
        if encoded.len() < 65536 {
            continue;
        }
        let data = STANDARD.decode(encoded).map_err(|_| Failure::Invalid)?;
        let key = format!("{:x}", Sha256::digest(&data));
        let dir = blobs(c)?;
        std::fs::create_dir_all(&dir).map_err(io)?;
        let dest = dir.join(&key);
        if !dest.exists() {
            let temp = dir.join(new_id());
            let mut file = std::fs::File::create_new(&temp).map_err(io)?;
            file.write_all(&data).map_err(io)?;
            file.sync_all().map_err(io)?;
            std::fs::rename(&temp, &dest).map_err(io)?;
        } else if std::fs::read(&dest).map_err(io)? != data {
            return Err(Failure::Invalid);
        }
        a["data"] = json!({"blob":key});
    }
    Ok(())
}
fn restore(c: &Connection, meta: &mut V) -> Result<()> {
    use base64::{engine::general_purpose::STANDARD, Engine};
    for a in meta["attachments"].as_array_mut().ok_or(Failure::Invalid)? {
        if a["data"].is_string() {
            continue;
        }
        let key = string(&a["data"]["blob"])?;
        if key.len() != 64 || !key.bytes().all(|b| b.is_ascii_hexdigit()) {
            return Err(Failure::Invalid);
        }
        let data = std::fs::read(blobs(c)?.join(key)).map_err(io)?;
        if format!("{:x}", Sha256::digest(&data)) != key {
            return Err(Failure::Invalid);
        }
        a["data"] = json!(STANDARD.encode(data));
    }
    Ok(())
}
