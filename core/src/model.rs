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
    let timestamp = now();
    json!({"id":new_id(),"folder":folder,"document":document::encode(&body),"attachments":[],"pinned":false,
        "publication":"draft","created":timestamp,"updated":timestamp})
    .to_string()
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
