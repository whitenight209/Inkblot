// One task per editor block keeps UTF-16 positions independent of nesting.
// A contiguous run of deeper blocks belongs to the preceding task.
use super::*;

pub const MAX_DEPTH: usize = 8;

pub fn depth(block: &V) -> Option<usize> {
    (block["type"] == "taskList")
        .then(|| block["content"][0]["attrs"]["depth"].as_u64().unwrap_or(0) as usize)
}

pub fn set_depth(block: &mut V, level: usize) {
    let attrs = &mut block["content"][0]["attrs"];
    if level == 0 {
        if let Some(map) = attrs.as_object_mut() {
            map.remove("depth");
        }
    } else {
        attrs["depth"] = json!(level);
    }
}

pub fn normalize(blocks: &mut [V]) {
    let mut allowed = 0;
    for block in blocks {
        if let Some(d) = depth(block) {
            if d > allowed {
                set_depth(block, allowed);
            }
            allowed = (d.min(allowed) + 1).min(MAX_DEPTH);
        } else {
            allowed = 0;
        }
    }
}

fn subtree_end(blocks: &[V], start: usize) -> usize {
    let level = depth(&blocks[start]);
    start
        + 1
        + blocks[start + 1..]
            .iter()
            .take_while(|b| depth(b) > level)
            .count()
}

pub fn shift(blocks: &mut [V], first: usize, last: usize, indent: bool) {
    // Include descendants of every selected parent, even for a partial selection.
    let mut stop = first;
    while stop <= last {
        if depth(&blocks[stop]).is_none() {
            return;
        }
        stop = subtree_end(blocks, stop);
    }
    let Some(level) = depth(&blocks[first]) else {
        return;
    };
    let selected = &blocks[first..stop];
    if indent {
        if first == 0
            || depth(&blocks[first - 1]) < Some(level)
            || selected.iter().any(|b| depth(b) == Some(MAX_DEPTH))
        {
            return;
        }
    } else if selected.iter().any(|b| depth(b) == Some(0)) {
        return;
    }
    for block in &mut blocks[first..stop] {
        let d = depth(block).unwrap();
        set_depth(block, if indent { d + 1 } else { d - 1 });
    }
}

// Reorder sibling subtrees as a unit. Top-level tasks may cross plain blocks.
pub fn move_block(blocks: &mut [V], index: usize, up: bool) -> usize {
    let level = depth(&blocks[index]).unwrap_or(0);
    let end = if depth(&blocks[index]).is_some() {
        subtree_end(blocks, index)
    } else {
        index + 1
    };
    if up {
        let Some(prev) = (0..index)
            .rev()
            .find(|&i| depth(&blocks[i]).unwrap_or(0) <= level)
        else {
            return index;
        };
        if depth(&blocks[prev]).unwrap_or(0) != level {
            return index;
        }
        blocks[prev..end].rotate_right(end - index);
        prev
    } else {
        if end == blocks.len() || depth(&blocks[end]).unwrap_or(0) != level {
            return index;
        }
        let next = if depth(&blocks[end]).is_some() {
            subtree_end(blocks, end)
        } else {
            end + 1
        };
        blocks[index..next].rotate_left(end - index);
        index + next - end
    }
}

pub fn promote_children(blocks: &mut [V], index: usize) {
    if depth(&blocks[index]).is_some() {
        let end = subtree_end(blocks, index);
        for block in &mut blocks[index + 1..end] {
            set_depth(block, depth(block).unwrap() - 1);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::tree::{TreeEditor, TreeFrame};

    fn edit(src: &str) -> std::sync::Arc<TreeEditor> {
        TreeEditor::new(document::encode(src).to_string()).unwrap()
    }

    fn cmd(e: &TreeEditor, name: &str, start: u32, end: u32) -> TreeFrame {
        e.command(name.into(), start, end, String::new()).unwrap()
    }

    fn markdown(f: TreeFrame) -> String {
        document::decode(&parse(&f.document).unwrap()).unwrap()
    }

    #[test]
    fn task_depth_format_roundtrip() {
        let src = "본문\n- [ ] 🌱\n  - [x] **완료**\n    - [ ] 세부\n  - [ ] 다음\n일반";
        let frame = edit(src).snapshot().unwrap();
        assert_eq!(frame.text, "본문\n🌱\n완료\n세부\n다음\n일반");
        assert_eq!(markdown(frame), src);
        assert_eq!(
            markdown(edit("- [ ] 부모\n\t- [ ] 자식").snapshot().unwrap()),
            "- [ ] 부모\n  - [ ] 자식"
        );
        for body in [
            "  - [ ] 원문",
            "본문\n  - [x] 원문",
            "- [x] A\n\n  - [x] B",
            "\x60\x60\x60\n- [ ] A\n  - [x] B\n\x60\x60\x60",
        ] {
            assert_eq!(markdown(edit(body).snapshot().unwrap()), body);
        }
    }

    #[test]
    fn task_depth_subtree_history() {
        let src = "- [ ] A\n- [x] B\n  - [ ] C\n- [ ] D";
        let e = edit(src);
        let nested = "- [ ] A\n  - [x] B\n    - [ ] C\n- [ ] D";
        assert_eq!(markdown(cmd(&e, "indentTask", 2, 2)), nested);
        assert_eq!(markdown(cmd(&e, "undo", 2, 2)), src);
        assert_eq!(markdown(cmd(&e, "redo", 2, 2)), nested);
        assert_eq!(markdown(cmd(&e, "outdentTask", 2, 2)), src);
        assert_eq!(markdown(cmd(&e, "indentTask", 2, 6)), nested);
        assert_eq!(
            markdown(cmd(&e, "toggle", 4, 4)),
            nested.replace("[ ] C", "[x] C")
        );
        assert_eq!(
            markdown(cmd(&e, "uncheck", 0, 0)),
            nested.replace("[x]", "[ ]")
        );
    }

    #[test]
    fn task_depth_selection_limits() {
        let e = edit("- [ ] A\n- [ ] B\n- [ ] C\nD\n- [ ] E");
        for (name, start, end) in [
            ("indentTask", 0, 0),
            ("outdentTask", 2, 2),
            ("indentTask", 2, 7),
            ("indentTask", 8, 8),
        ] {
            assert!(!cmd(&e, name, start, end).can_undo);
        }
        let nested = "- [ ] A\n  - [ ] B\n  - [ ] C\nD\n- [ ] E";
        assert_eq!(markdown(cmd(&e, "indentTask", 2, 6)), nested);
        assert_eq!(markdown(cmd(&e, "indentTask", 2, 2)), nested);
        let src = (0..=MAX_DEPTH + 1)
            .map(|i| format!("{}- [ ] x", "  ".repeat(i.min(MAX_DEPTH))))
            .collect::<Vec<_>>()
            .join("\n");
        let pos = 2 * (MAX_DEPTH + 1) as u32;
        assert_eq!(markdown(cmd(&edit(&src), "indentTask", pos, pos)), src);
        for value in [json!(-1), json!(1), json!(99999999), json!("1")] {
            let mut bad = document::encode("- [ ] root");
            bad["content"][0]["content"][0]["attrs"]["depth"] = value;
            assert!(TreeEditor::new(bad.to_string()).is_err());
        }
    }

    #[test]
    fn task_depth_newline_and_exit() {
        let src = "- [ ] A\n  - [x] 🌱";
        let e = edit(src);
        let next = e.input("A\n🌱\n".into(), 5).unwrap();
        assert_eq!(next.caret, 5);
        assert_eq!(markdown(next), format!("{src}\n  - [ ] "));
        assert_eq!(
            markdown(cmd(&e, "exitTask", 5, 5)),
            format!("{src}\n- [ ] ")
        );
        assert_eq!(markdown(cmd(&e, "exitTask", 5, 5)), format!("{src}\n"));
        assert_eq!(
            markdown(cmd(&edit(src), "component:task", 4, 4)),
            format!("{src}\n  - [ ] ")
        );
        assert_eq!(
            markdown(edit(src).input("A\n🌱\nB\nC".into(), 8).unwrap()),
            format!("{src}\n  - [ ] B\n  - [ ] C")
        );
    }

    #[test]
    fn task_depth_move_and_delete() {
        let e = edit("- [ ] A\n  - [x] B\n    - [ ] C\n  - [ ] D\n끝");
        assert_eq!(
            markdown(cmd(&e, "down", 2, 2)),
            "- [ ] A\n  - [ ] D\n  - [x] B\n    - [ ] C\n끝"
        );
        cmd(&e, "up", 4, 4);
        assert_eq!(
            markdown(cmd(&e, "down", 0, 0)),
            "끝\n- [ ] A\n  - [x] B\n    - [ ] C\n  - [ ] D"
        );
        assert_eq!(
            markdown(cmd(&e, "deleteBlock", 2, 2)),
            "끝\n- [x] B\n  - [ ] C\n- [ ] D"
        );
    }
}
