use super::*;

// Only the folder hierarchy crosses the bridge, never note bodies or attachments.
#[derive(uniffi::Record)]
pub struct TagFolder {
    pub id: String,
    pub parent: Option<String>,
    pub defaults: Vec<String>,
}

#[uniffi::export]
pub fn normalize_tags(tags: Vec<String>) -> Result<Vec<String>> {
    let mut seen = HashSet::new();
    let mut result = vec![];
    for raw in &tags {
        let raw = raw.trim();
        if raw.is_empty() {
            continue;
        }
        let tag = raw.strip_prefix('#').unwrap_or(raw);
        if tag.is_empty()
            || !tag
                .chars()
                .all(|c| c.is_alphanumeric() || c == '_' || c == '-')
        {
            return Err(Failure::Invalid);
        }
        if seen.insert(tag) {
            result.push(tag.to_owned());
        }
    }
    Ok(result)
}

// Snapshot once at creation. Moving or reopening a note never consults defaults.
#[uniffi::export]
pub fn create_tagged_note(
    folder: String,
    body: String,
    folders: Vec<TagFolder>,
    extra: Vec<String>,
) -> Result<String> {
    let tree: HashMap<_, _> = folders.iter().map(|f| (f.id.as_str(), f)).collect();
    if tree.len() != folders.len() {
        return Err(Failure::Invalid);
    }
    let mut path = Vec::new();
    let mut cursor = Some(folder.as_str());
    while let Some(id) = cursor {
        if path.len() >= tree.len() {
            return Err(Failure::Invalid);
        }
        let node = tree.get(id).ok_or(Failure::Invalid)?;
        path.push(node);
        cursor = node.parent.as_deref();
    }
    let tags = normalize_tags(
        path.into_iter()
            .rev()
            .flat_map(|f| f.defaults.iter().cloned())
            .chain(extra)
            .collect(),
    )?;
    let mut note = model::new_note(folder, body);
    if !tags.is_empty() {
        note["assignedTags"] = json!(tags);
    }
    Ok(note.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    fn node(id: &str, p: Option<&str>, tags: &[&str]) -> TagFolder {
        TagFolder {
            id: id.into(),
            parent: p.map(String::from),
            defaults: tags.iter().map(|s| s.to_string()).collect(),
        }
    }

    #[test]
    fn only_ancestors_in_root_order() {
        let tree = vec![
            node("b", Some("a"), &["#업무", "macOS"]),
            node("c", None, &["private"]),
            node("a", None, &[" 업무 ", "dev_1"]),
        ];
        let raw = create_tagged_note(
            "b".into(),
            String::new(),
            tree,
            vec!["macOS".into(), "pre-release".into()],
        )
        .unwrap();
        let note = parse(&raw).unwrap();
        assert_eq!(
            note["assignedTags"],
            json!(["업무", "dev_1", "macOS", "pre-release"])
        );
        assert!(tree::plain(&note["document"]).unwrap().is_empty());
    }
    #[test]
    fn invalid_hierarchy_and_invalid_tokens_fail() {
        for parent in ["a", "unknown"] {
            assert!(create_tagged_note(
                "a".into(),
                String::new(),
                vec![node("a", Some(parent), &[])],
                vec![]
            )
            .is_err());
        }
        for token in ["#", "##a", "two words", "a/b", "a\nb"] {
            assert!(normalize_tags(vec![token.to_string()]).is_err());
        }
    }
}
