use super::*;
fn index(rows: &V) -> Result<HashMap<&str, &V>> {
    array(rows)?.iter().map(|v| Ok((id(v)?, v))).collect()
}
#[uniffi::export]
pub fn merge_library(local: String, remote: String, base: Option<String>) -> Result<String> {
    let mut mine = parse(&local)?;
    let mut out = parse(&remote)?;
    let mut before = base.as_deref().map(parse).transpose()?;
    convert_folders(&mut mine)?;
    convert_folders(&mut out)?;
    if let Some(b) = &mut before {
        convert_folders(b)?;
    }
    validate(&mine)?;
    validate(&out)?;
    if let Some(b) = &before {
        validate(b)?;
        if *b == out && mine["folders"][0]["id"] == out["folders"][0]["id"] {
            return Ok(mine.to_string());
        }
    }
    let home = out["folders"][0]["id"].clone();
    let old = mine["folders"][0]["id"].clone();
    if home != old {
        if before.is_some() || array(&mine["folders"])?.iter().any(|v| v["id"] == home) {
            return Err(Failure::Invalid);
        }
        mine["folders"][0]["id"] = home.clone();
        for (key, f) in [("folders", "parent"), ("notes", "folder")] {
            for item in mine[key].as_array_mut().unwrap() {
                if item[f] == old {
                    item[f] = home.clone()
                }
            }
        }
    }
    for key in ["folders", "notes"] {
        let prior = match &before {
            Some(b) => index(&b[key])?,
            None => HashMap::new(),
        };
        let here = index(&mine[key])?;
        let there = index(&out[key])?;
        let mut merged = vec![];
        for item in array(&out[key])? {
            let k = id(item)?;
            let prev = prior.get(k).copied();
            let edit = here.get(k).copied();
            if Some(item) == prev {
                if let Some(e) = edit {
                    merged.push(e.clone())
                }
            } else {
                merged.push(item.clone());
                if let Some(e) = edit.filter(|v| Some(*v) != prev && *v != item && key != "folders")
                {
                    let mut copy = e.clone();
                    copy["id"] = json!(new_id());
                    copy["document"]["content"].as_array_mut().ok_or(Failure::Invalid)?
                            .insert(0, json!({"type":"paragraph","content":[{"type":"text","text":"충돌 사본"}]}));
                    merged.push(copy);
                }
            }
        }
        for item in array(&mine[key])? {
            let k = id(item)?;
            if !there.contains_key(k) && prior.get(k).copied() != Some(item) {
                merged.push(item.clone())
            }
        }
        out[key] = V::Array(merged);
    }
    let folders: HashSet<_> = array(&out["folders"])?
        .iter()
        .map(|f| f["id"].clone())
        .collect();
    for n in out["notes"].as_array_mut().unwrap() {
        if !folders.contains(&n["folder"]) {
            n["folder"] = home.clone()
        }
    }
    for f in out["folders"].as_array_mut().unwrap() {
        if f.get("parent").is_some() && !folders.contains(&f["parent"]) {
            f.as_object_mut().unwrap().remove("parent");
        }
    }
    validate(&out)?;
    Ok(out.to_string())
}

// The manifest carries order and permanent deletions. Unchanged notes stay on the peer.
#[uniffi::export]
pub fn make_delta(library: String, base: String) -> Result<String> {
    delta_since(&library, &manifest(&base)?)
}

use sha2::{Digest, Sha256};
pub type Manifest = HashMap<String, [u8; 32]>;
fn digest(n: &V) -> [u8; 32] {
    Sha256::digest(n.to_string()).into()
}

pub fn manifest(library: &str) -> Result<Manifest> {
    let db = parse(library)?;
    validate(&db)?;
    array(&db["notes"])?
        .iter()
        .map(|n| Ok((id(n)?.to_string(), digest(n))))
        .collect()
}

pub fn delta_since(library: &str, old: &Manifest) -> Result<String> {
    let mut next = parse(library)?;
    validate(&next)?;
    let rows = next["notes"].as_array_mut().ok_or(Failure::Invalid)?;
    let order = rows.iter().map(|n| n["id"].clone()).collect();
    rows.retain(|n| old.get(n["id"].as_str().unwrap()) != Some(&digest(n)));
    next["noteOrder"] = V::Array(order);
    Ok(next.to_string())
}
#[uniffi::export]
pub fn apply_delta(payload: String, base: String) -> Result<String> {
    let mut next = parse(&payload)?;
    let prev = parse(&base)?;
    if let Some(order) = next.get("noteOrder") {
        let mut known = index(&prev["notes"])?;
        let changed = index(&next["notes"])?;
        let mut pending: HashSet<_> = changed.keys().copied().collect();
        if pending.len() != array(&next["notes"])?.len() {
            return Err(Failure::Invalid);
        }
        known.extend(changed);
        let mut rows = vec![];
        for k in array(order)? {
            pending.remove(string(k)?);
            rows.push(known.remove(string(k)?).ok_or(Failure::Invalid)?.clone());
        }
        if !pending.is_empty() {
            return Err(Failure::Invalid);
        }
        next["notes"] = V::Array(rows);
        next.as_object_mut().unwrap().remove("noteOrder");
    }
    convert_folders(&mut next)?;
    validate(&next)?;
    Ok(next.to_string())
}

#[cfg(test)]
mod folder_tests {
    use super::*;
    #[test]
    fn previous_base_and_new_folder_share_one_identity() {
        let home = new_id();
        let saved = new_id();
        let existing = model::new_note(home.clone(), "메모 #기록".into());
        let old = json!({"version":2,"folders":[{"id":home,"name":"메모"}],
            "smart":[{"id":saved,"name":"기록","query":"#기록"}],"notes":[existing]});
        let mut next = old.clone();
        assert!(convert_folders(&mut next).unwrap());
        assert!(!convert_folders(&mut next).unwrap());
        let draft = model::new_note(saved.clone(), "".into());
        let mut local = next.clone();
        local["notes"].as_array_mut().unwrap().push(draft.clone());
        let merged =
            merge_library(local.to_string(), next.to_string(), Some(old.to_string())).unwrap();
        assert_eq!(parse(&merged).unwrap(), local);
        let patch = make_delta(merged, old.to_string()).unwrap();
        let result = parse(&apply_delta(patch, old.to_string()).unwrap()).unwrap();
        assert_eq!(result, local);
        assert_eq!(result["notes"][0]["folder"], home);
        assert_eq!(result["notes"][1]["folder"], saved);
        assert_eq!(result["folders"][1], json!({"id":saved,"name":"기록"}));
    }
}
