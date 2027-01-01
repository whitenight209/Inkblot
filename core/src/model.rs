use super::*;
use std::time::{SystemTime, UNIX_EPOCH};

fn now() -> f64 {
    // Existing Inkblot dates count seconds since 2001-01-01 UTC.
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs_f64()
        - 978307200.0
}

#[uniffi::export]
pub fn create_note(folder: String, body: String) -> String {
    new_note(folder, body).to_string()
}

pub(super) fn new_note(folder: String, body: String) -> V {
    let timestamp = now();
    json!({"id":new_id(),"folder":folder,"document":document::encode(&body),"attachments":[],"pinned":false,
        "publication":"draft","created":timestamp,"updated":timestamp})
}

#[uniffi::export]
pub fn create_folder(name: String, parent: Option<String>) -> String {
    let mut f = json!({"id":new_id(),"name":name.trim()});
    if let Some(p) = parent {
        f["parent"] = json!(p)
    }
    f.to_string()
}

#[derive(uniffi::Enum)]
pub enum NoteCommand {
    Pin,
    Trash,
    Restore,
    Move,
    Publish,
    Draft,
}

#[uniffi::export]
pub fn change_note(note: String, command: NoteCommand, folder: Option<String>) -> Result<String> {
    let mut n = parse(&note)?;
    id(&n)?;
    let deleted = !n["deleted"].is_null();
    match command {
        NoteCommand::Restore => {
            n.as_object_mut().unwrap().remove("deleted");
        }
        NoteCommand::Move => {
            let target = folder.ok_or(Failure::Invalid)?;
            Uuid::parse_str(&target).map_err(|_| Failure::Invalid)?;
            n["folder"] = json!(target);
            n.as_object_mut().unwrap().remove("deleted");
        }
        _ if deleted => return Err(Failure::Invalid),
        NoteCommand::Pin => n["pinned"] = json!(!n["pinned"].as_bool().ok_or(Failure::Invalid)?),
        NoteCommand::Trash => n["deleted"] = json!(now()),
        NoteCommand::Publish => n["publication"] = json!("published"),
        NoteCommand::Draft => n["publication"] = json!("draft"),
    }
    Ok(n.to_string())
}
#[test]
fn commands_preserve_contents() {
    let folder = new_id();
    let original = create_note(folder.clone(), "한글".into());
    let trash = change_note(original.clone(), NoteCommand::Trash, None).unwrap();
    assert!(change_note(trash.clone(), NoteCommand::Publish, None).is_err());
    assert_eq!(
        change_note(trash, NoteCommand::Restore, None).unwrap(),
        original
    );
}

/// Apply a selection as one edit. Never purge an item restored on another device.
#[uniffi::export]
pub fn edit_selection(
    library: String,
    ids: Vec<String>,
    in_trash: bool,
    folder: Option<String>,
) -> Result<String> {
    let mut db = parse(&library)?;
    validate(&db)?;
    if let Some(dest) = folder.as_deref() {
        if !array(&db["folders"])?.iter().any(|f| f["id"] == dest) {
            return Err(Failure::Invalid);
        }
    }
    let permanent = in_trash && folder.is_none();
    let mut selected: HashSet<_> = ids.iter().map(|s| s.to_ascii_uppercase()).collect();
    if selected.is_empty() || selected.len() != ids.len() {
        return Err(Failure::Invalid);
    }
    let timestamp = now();
    let notes = db["notes"].as_array_mut().ok_or(Failure::Invalid)?;
    for n in notes.iter_mut() {
        if selected.remove(&id(n)?.to_ascii_uppercase()) {
            if in_trash == n["deleted"].is_null() {
                return Err(Failure::Invalid);
            }
            if let Some(dest) = &folder {
                n["folder"] = json!(dest);
                n.as_object_mut().unwrap().remove("deleted");
            } else if !permanent {
                n["deleted"] = json!(timestamp);
            }
        }
    }
    if !selected.is_empty() {
        return Err(Failure::Invalid);
    }
    if permanent {
        let remove: HashSet<_> = ids.iter().map(|s| s.to_ascii_uppercase()).collect();
        notes.retain(|n| !remove.contains(&n["id"].as_str().unwrap().to_ascii_uppercase()));
    }
    Ok(db.to_string())
}

#[test]
fn selection_is_atomic() {
    let folder = new_id();
    let notes: Vec<_> = (0..3)
        .map(|_| parse(&create_note(folder.clone(), String::new())).unwrap())
        .collect();
    let ids: Vec<_> = notes[..2]
        .iter()
        .map(|n| id(n).unwrap().to_string())
        .collect();
    let db = json!({"version":2,"folders":[{"id":folder,"name":"메모"}],"smart":[],"notes":notes})
        .to_string();
    assert!(edit_selection(db.clone(), ids.clone(), true, None).is_err());
    assert!(edit_selection(db.clone(), vec![ids[0].clone(), new_id()], false, None).is_err());
    let trash = edit_selection(db, ids.clone(), false, None).unwrap();
    let dest = new_id();
    let mut with_dest = parse(&trash).unwrap();
    with_dest["folders"]
        .as_array_mut()
        .unwrap()
        .push(json!({"id":dest,"name":"이동"}));
    assert!(edit_selection(with_dest.to_string(), ids.clone(), true, Some(new_id())).is_err());
    let moved = parse(
        &edit_selection(with_dest.to_string(), ids.clone(), true, Some(dest.clone())).unwrap(),
    )
    .unwrap();
    for i in 0..2 {
        assert_eq!(moved["notes"][i]["folder"], dest);
        assert!(moved["notes"][i].get("deleted").is_none());
    }
    assert_eq!(moved["notes"][2], notes[2]);
    let rows = parse(&trash).unwrap();
    assert!(rows["notes"][0]["deleted"].is_number());
    assert_eq!(rows["notes"][0]["deleted"], rows["notes"][1]["deleted"]);
    assert_eq!(
        parse(&edit_selection(trash, ids, true, None).unwrap()).unwrap()["notes"],
        json!([notes[2]])
    );
}
