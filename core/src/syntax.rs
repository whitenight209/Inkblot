use crate::tree::TreeRun;
use arborium::Highlighter;
use rustaco_core::Rope;
use std::cell::RefCell;

thread_local! {
    static PARSER: RefCell<Highlighter> = RefCell::new(Highlighter::new());
}

// Parse in the context of the block (including multiline comments). Only
// transfer visible color runs. AppKit owns colors, fonts and accessibility.
#[uniffi::export]
pub fn highlight_code(source: String, language: String, start: u32, end: u32) -> Vec<TreeRun> {
    if language.is_empty() || start >= end || source.is_empty() {
        return vec![];
    }
    let Ok(spans) = PARSER.with_borrow_mut(|h| h.highlight_spans(&language, &source)) else {
        return vec![];
    };
    let rope = Rope::from_str(&source);
    let offset = |byte: u32| rope.char_to_utf16_cu(rope.byte_to_char(byte as usize)) as u32;
    let mut runs: Vec<TreeRun> = vec![];
    for span in spans {
        let kind = match span.capture.split('.').next().unwrap_or("") {
            "comment" => "comment",
            "string" | "character" => "string",
            "number" | "float" => "number",
            "keyword" | "boolean" | "constant" | "include" | "conditional" | "repeat"
            | "storageclass" | "exception" => "keyword",
            "function" | "method" | "tag" | "property" | "constructor" => "identifier",
            "markup" | "punctuation" if language == "markdown" => "keyword",
            _ => continue,
        };
        if span.start >= span.end || span.end as usize > source.len() {
            continue;
        }
        let lo = offset(span.start).max(start);
        let hi = offset(span.end).min(end);
        if lo >= hi {
            continue;
        }
        if let Some(last) = runs.last_mut() {
            if last.style == kind && lo >= last.start && lo <= last.end {
                last.end = last.end.max(hi);
                continue;
            }
        }
        runs.push(TreeRun {
            start: lo,
            end: hi,
            style: kind.into(),
            value: String::new(),
        });
    }
    runs
}
