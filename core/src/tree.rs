// All public offsets are UTF-16, as used by TextKit and Compose. The UI never
// edits delimiters: it sends a text replacement or a command on a selection.
use super::*;
use std::collections::VecDeque;
use std::sync::{Arc, Mutex};

#[derive(Clone, uniffi::Record)]
pub struct TreeRun {
    pub start: u32,
    pub end: u32,
    pub style: String,
    pub value: String,
}
#[derive(uniffi::Record)]
pub struct TreeFrame {
    pub document: String,
    pub text: String,
    pub runs: Vec<TreeRun>,
    pub caret: u32,
    pub can_undo: bool,
    pub can_redo: bool,
    pub changed_from: u32,
    pub changed_to: u32,
}
fn units(s: &str) -> usize {
    s.encode_utf16().count()
}
fn cut(s: &str, n: usize) -> Result<usize> {
    let mut p = 0;
    for (i, c) in s.char_indices() {
        if n == p {
            return Ok(i);
        }
        p += c.len_utf16();
        if p > n {
            break;
        }
    }
    if p == n {
        Ok(s.len())
    } else {
        Err(Failure::Invalid)
    }
}
fn children(v: &V) -> Result<&[V]> {
    match v.get("content") {
        Some(a) => Ok(array(a)?.as_slice()),
        None => Ok(&[]),
    }
}
fn kind(v: &V) -> Result<&str> {
    string(&v["type"])
}
fn mark_type(v: &V) -> Result<&str> {
    let k = kind(v)?;
    match k {
        "bold" | "italic" | "underline" | "strike" | "code" | "highlight" => Ok(k),
        "link" if v["attrs"]["href"].is_string() => Ok(k),
        _ => Err(Failure::Invalid),
    }
}
pub fn check(doc: &V) -> Result<()> {
    if kind(doc)? != "doc" || children(doc)?.is_empty() {
        return Err(Failure::Invalid);
    }
    let mut allowed_depth = 0;
    for block in children(doc)? {
        let k = kind(block)?;
        if let Some(d) = tasks::depth(block) {
            let attrs = &block["content"][0]["attrs"];
            if d > allowed_depth || attrs.get("depth").is_some_and(|n| !n.is_u64()) {
                return Err(Failure::Invalid);
            }
            allowed_depth = (d + 1).min(tasks::MAX_DEPTH);
        } else {
            allowed_depth = 0;
        }
        if k == "heading" && !matches!(block["attrs"]["level"].as_u64(), Some(1..=6)) {
            return Err(Failure::Invalid);
        }
        let lines = leaves(block)?;
        for (leaf, _) in lines {
            for item in children(leaf)? {
                if kind(item)? != "text"
                    || string(&item["text"])?.is_empty()
                    || item.get("content").is_some()
                {
                    return Err(Failure::Invalid);
                }
                if let Some(marks) = item.get("marks") {
                    let mut types = HashSet::new();
                    for mark in array(marks)? {
                        if !types.insert(mark_type(mark)?) || k == "codeBlock" {
                            return Err(Failure::Invalid);
                        }
                    }
                }
            }
        }
    }
    Ok(())
}
// A leaf is an editable text container. The separator before a table cell
// is a tab, before a row a newline. These separators aren't stored as text.
fn leaves(b: &V) -> Result<Vec<(&V, &'static str)>> {
    let mut rows = vec![];
    match kind(b)? {
        "heading" | "paragraph" | "codeBlock" => rows.push((b, "")),
        "blockquote" => rows.push((&b["content"][0], "")),
        "taskList" | "bulletList" | "orderedList" => {
            let item = &b["content"][0];
            if kind(b)? == "taskList" {
                if kind(item)? != "taskItem" || !item["attrs"]["checked"].is_boolean() {
                    return Err(Failure::Invalid);
                }
            } else if kind(item)? != "listItem" {
                return Err(Failure::Invalid);
            }
            if children(item)?.len() != 1 {
                return Err(Failure::Invalid);
            }
            rows.push((&item["content"][0], ""))
        }
        "horizontalRule" => {
            if !children(b)?.is_empty() {
                return Err(Failure::Invalid);
            }
            return Ok(vec![(b, "")]);
        }
        "table" => {
            let mut width = None;
            for (i, row) in children(b)?.iter().enumerate() {
                let cols = children(row)?;
                if kind(row)? != "tableRow"
                    || cols.is_empty()
                    || *width.get_or_insert(cols.len()) != cols.len()
                {
                    return Err(Failure::Invalid);
                }
                for (j, cell) in cols.iter().enumerate() {
                    if !matches!(kind(cell)?, "tableHeader" | "tableCell")
                        || children(cell)?.len() != 1
                    {
                        return Err(Failure::Invalid);
                    }
                    rows.push((
                        &cell["content"][0],
                        if j > 0 {
                            "\t"
                        } else if i > 0 {
                            "\n"
                        } else {
                            ""
                        },
                    ));
                }
            }
            if rows.is_empty() {
                return Err(Failure::Invalid);
            }
        }
        _ => return Err(Failure::Invalid),
    }
    if matches!(
        kind(b)?,
        "taskList" | "bulletList" | "orderedList" | "blockquote"
    ) && children(b)?.len() != 1
    {
        return Err(Failure::Invalid);
    }
    if rows
        .iter()
        .any(|(l, _)| !std::ptr::eq(*l, b) && l["type"] != "paragraph")
    {
        return Err(Failure::Invalid);
    }
    Ok(rows)
}
fn leaf_mut(b: &mut V, index: usize) -> Result<&mut V> {
    match kind(b)? {
        "heading" | "paragraph" | "codeBlock" => Ok(b),
        "blockquote" => Ok(&mut b["content"][0]),
        "taskList" | "bulletList" | "orderedList" => Ok(&mut b["content"][0]["content"][0]),
        "table" => {
            let width = children(&b["content"][0])?.len();
            Ok(&mut b["content"][index / width]["content"][index % width]["content"][0])
        }
        "horizontalRule" => {
            *b = para(vec![]);
            Ok(b)
        }
        _ => Err(Failure::Invalid),
    }
}
fn blank_table() -> V {
    let cell = |kind: &str| json!({"type":kind,"content":[para(vec![])]});
    let row = |kind: &str| json!({"type":"tableRow","content":[cell(kind),cell(kind)]});
    json!({"type":"table","content":[row("tableHeader"),row("tableCell")]})
}
// Cell ordinals come from the projection, not byte offsets in the rendered text.
// Preserve every unaffected cell including its marks and links.
fn edit_table(table: &mut V, leaf: usize, op: &str) -> Result<usize> {
    let rows = table["content"].as_array_mut().ok_or(Failure::Invalid)?;
    let mut width = children(&rows[0])?.len();
    let (mut r, mut c) = (leaf / width, leaf % width);
    let empty = || json!({"type":"tableCell","content":[para(vec![])]});
    match op {
        "addRow" | "rowAbove" | "rowBelow" => {
            r = if op == "addRow" {
                rows.len()
            } else {
                r + usize::from(op == "rowBelow")
            };
            rows.insert(r, json!({"type":"tableRow","content":vec![empty();width]}));
        }
        "deleteRow" if rows.len() > 1 => {
            rows.remove(r);
            r = r.min(rows.len() - 1);
        }
        "addColumn" | "columnLeft" | "columnRight" => {
            c = if op == "addColumn" {
                width
            } else {
                c + usize::from(op == "columnRight")
            };
            for row in rows.iter_mut() {
                row["content"]
                    .as_array_mut()
                    .ok_or(Failure::Invalid)?
                    .insert(c, empty());
            }
            width += 1;
        }
        "deleteColumn" if width > 1 => {
            for row in rows.iter_mut() {
                row["content"]
                    .as_array_mut()
                    .ok_or(Failure::Invalid)?
                    .remove(c);
            }
            width -= 1;
            c = c.min(width - 1);
        }
        _ => return Err(Failure::Invalid),
    }
    for (i, row) in rows.iter_mut().enumerate() {
        for cell in row["content"].as_array_mut().ok_or(Failure::Invalid)? {
            cell["type"] = json!(if i == 0 { "tableHeader" } else { "tableCell" });
        }
    }
    Ok(r * width + c)
}
fn para(items: Vec<V>) -> V {
    json!({"type":"paragraph","content":items})
}
fn wrap(style: &str, items: Vec<V>) -> Result<V> {
    let p = para(items);
    Ok(match style {
        "paragraph" => p,
        "title" | "heading" | "sub" => {
            json!({"type":"heading","attrs":{"level":if style=="title"{1}else if style=="heading"{2}else{3}},"content":p["content"]})
        }
        "task" => {
            json!({"type":"taskList","content":[{"type":"taskItem","attrs":{"checked":false},"content":[p]}]})
        }
        "bullet" | "number" => {
            json!({"type":if style=="bullet"{"bulletList"}else{"orderedList"},"content":[{"type":"listItem","content":[p]}]})
        }
        "quote" => json!({"type":"blockquote","content":[p]}),
        "codeBlock" => {
            let mut block = p;
            block["type"] = json!("codeBlock");
            for t in block["content"].as_array_mut().unwrap() {
                t.as_object_mut().unwrap().remove("marks");
            }
            block
        }
        _ => return Err(Failure::Invalid),
    })
}
#[derive(Clone, Copy)]
struct Site {
    block: usize,
    leaf: usize,
    lo: usize,
    hi: usize,
}
#[derive(Default)]
struct View {
    text: String,
    runs: Vec<TreeRun>,
    sites: Vec<Site>,
    length: usize,
}
impl View {
    fn put(&mut self, s: &str) {
        self.text.push_str(s);
        self.length += units(s)
    }
    fn run(&mut self, start: usize, style: &str, value: String) {
        self.runs.push(TreeRun {
            start: start as u32,
            end: self.length as u32,
            style: style.into(),
            value,
        })
    }
    fn at(&self, pos: usize) -> Result<Site> {
        self.sites
            .iter()
            .find(|s| s.lo <= pos && pos <= s.hi)
            .copied()
            .ok_or(Failure::Invalid)
    }
}
// Keep links as normal linked text on disk and in exports. TextKit treats a
// rich preview as a single attachment, including for UTF-16 edits and undo.
fn preview_style(mark: &V) -> Option<&'static str> {
    if mark["type"] != "link" { return None; }
    match mark["attrs"]["display"].as_str()? {
        "inline" => Some("linkInline"),
        "card" => Some("linkCard"),
        _ => None,
    }
}

fn is_preview(t: &V) -> bool {
    t.get("marks").and_then(V::as_array)
        .is_some_and(|ms| ms.iter().any(|m| preview_style(m).is_some()))
}

fn project(doc: &V) -> Result<View> {
    project_text(doc, true)
}
fn project_text(doc: &V, editing: bool) -> Result<View> {
    let mut v = View::default();
    let mut number = 0;
    for (i, b) in children(doc)?.iter().enumerate() {
        if i != 0 {
            v.put("\n")
        }
        let start = v.length;
        for (j, (l, sep)) in leaves(b)?.into_iter().enumerate() {
            v.put(sep);
            let lo = v.length;
            for t in children(l)? {
                let at = v.length;
                if editing && is_preview(t) {
                    v.put("\u{fffc}")
                } else {
                    v.put(string(&t["text"])?)
                }
                if let Some(ms) = t.get("marks") {
                    for m in array(ms)? {
                        v.run(
                            at,
                            preview_style(m).unwrap_or(kind(m)?),
                            m["attrs"]["href"].as_str().unwrap_or("").into(),
                        )
                    }
                }
            }
            v.sites.push(Site {
                block: i,
                leaf: j,
                lo,
                hi: v.length,
            });
            if kind(b)? == "table" {
                v.run(lo, "cell", j.to_string())
            }
        }
        if kind(b)? != "orderedList" {
            number = 0
        }
        let label = match kind(b)? {
            "taskList" => if b["content"][0]["attrs"]["checked"] == true {
                "☑"
            } else {
                "☐"
            }
            .into(),
            "bulletList" => "•".into(),
            "blockquote" => "▎".into(),
            "horizontalRule" => "―".into(),
            "orderedList" => {
                number = b["attrs"]["start"].as_u64().unwrap_or(number + 1);
                format!("{number}.")
            }
            "heading" => b["attrs"]["level"].to_string(),
            "codeBlock" => b["attrs"]["language"].as_str().unwrap_or("").to_owned(),
            _ => String::new(),
        };
        v.run(start, kind(b)?, label)
    }
    Ok(v)
}
pub fn plain(doc: &V) -> Result<String> {
    Ok(project_text(doc, false)?.text)
}
#[uniffi::export]
pub fn document_text(document: String) -> Result<String> {
    let d = parse(&document)?;
    check(&d)?;
    plain(&d)
}

#[uniffi::export]
pub fn document_contains(document: String, feature: String) -> Result<bool> {
    let doc = parse(&document)?;
    check(&doc)?;
    Ok(children(&doc)?.iter().any(|block| match feature.as_str() {
        "table" => block["type"] == "table",
        "task" | "done" => {
            block["type"] == "taskList"
                && block["content"][0]["attrs"]["checked"] == (feature == "done")
        }
        _ => false,
    }))
}

fn split(items: &[V], n: usize) -> Result<(Vec<V>, Vec<V>)> {
    let mut a = vec![];
    let mut b = vec![];
    let mut pos = 0;
    for t in items {
        let s = string(&t["text"])?;
        let end = pos + if is_preview(t) { 1 } else { units(s) };
        if end <= n {
            a.push(t.clone())
        } else if n <= pos {
            b.push(t.clone())
        } else {
            let (l, r) = s.split_at(cut(s, n - pos)?);
            let mut item = t.clone();
            item["text"] = json!(l);
            a.push(item);
            let mut item = t.clone();
            item["text"] = json!(r);
            b.push(item)
        }
        pos = end;
    }
    if n > pos {
        return Err(Failure::Invalid);
    }
    Ok((a, b))
}
fn normalized(items: Vec<V>) -> Vec<V> {
    let mut out: Vec<V> = vec![];
    for t in items {
        if let Some(prev) = out.last_mut() {
            if prev["marks"] == t["marks"] && !is_preview(&t) {
                prev["text"] = json!(format!(
                    "{}{}",
                    prev["text"].as_str().unwrap(),
                    t["text"].as_str().unwrap()
                ));
                continue;
            }
        }
        out.push(t)
    }
    out
}
fn set(b: &mut V, leaf: usize, items: Vec<V>) -> Result<()> {
    leaf_mut(b, leaf)?["content"] = V::Array(normalized(items));
    Ok(())
}
fn marked(s: &str, marks: &[V]) -> V {
    let mut t = json!({"type":"text","text":s});
    if !marks.is_empty() {
        t["marks"] = json!(marks)
    }
    t
}
fn marks(t: &V) -> Vec<V> {
    t["marks"].as_array().cloned().unwrap_or_default()
}
fn toggle(ms: &mut Vec<V>, m: &V, remove: bool) {
    ms.retain(|x| x["type"] != m["type"]);
    if !remove {
        ms.push(m.clone())
    }
}
// Code has a single text buffer. Offsets crossing the document boundary are
// UTF-16; Rustaco uses Unicode scalar offsets. Keep history in the parent tree.
fn edit_code(
    doc: &mut V,
    view: &View,
    start: usize,
    end: usize,
    replacement: Option<&str>,
) -> Result<usize> {
    use rustaco_core::{Document, Selection, Selections};
    let site = view.at(start)?;
    let block = &mut doc["content"][site.block];
    if end < start || end > site.hi || kind(block)? != "codeBlock" {
        return Err(Failure::Invalid);
    }
    let source = &view.text[cut(&view.text, site.lo)?..cut(&view.text, site.hi)?];
    let mut code = Document::new(source);
    let offset = |pos: usize| -> Result<usize> {
        let units = pos - site.lo;
        let ch = code.rope().try_utf16_cu_to_char(units).map_err(|_| Failure::Invalid)?;
        if code.rope().char_to_utf16_cu(ch) != units {
            return Err(Failure::Invalid);
        }
        Ok(ch)
    };
    let selection = Selection::new(offset(start)?, offset(end)?);
    code.set_selections(Selections::single(selection));
    if let Some(text) = replacement {
        code.insert(text);
    } else {
        // Use Rustaco's default newline policy, including existing indentation and EOL.
        code.newline();
    }
    let caret = site.lo + code.rope().char_to_utf16_cu(code.selections().primary().head);
    let text = code.text();
    set(block, 0, if text.is_empty() { vec![] } else { vec![marked(&text, &[])] })?;
    Ok(caret)
}

fn replace(
    doc: &mut V,
    v: &View,
    start: usize,
    end: usize,
    input: &str,
    pending: Option<&[V]>,
) -> Result<()> {
    let a = v.at(start)?;
    let b = v.at(end)?;
    if a.block == b.block && doc["content"][a.block]["type"] == "codeBlock" {
        return edit_code(doc, v, start, end, Some(input)).map(|_| ());
    }
    let blocks = doc["content"].as_array_mut().ok_or(Failure::Invalid)?;
    let mut first = blocks[a.block].clone();
    let (prefix, _) = split(children(leaves(&first)?[a.leaf].0)?, start - a.lo)?;
    let (_, suffix) = split(children(leaves(&blocks[b.block])?[b.leaf].0)?, end - b.lo)?;
    let mut style = prefix
        .last()
        .or(suffix.first())
        .map(marks)
        .unwrap_or_default();
    if let Some(m) = pending {
        style = m.to_vec()
    } else {
        // Typed text beside an attachment or at the edge of a link is plain.
        style.retain(|mark| {
            mark["type"] != "link" || (preview_style(mark).is_none()
                && prefix.last().is_some_and(|t| marks(t).contains(mark))
                && suffix.first().is_some_and(|t| marks(t).contains(mark)))
        });
    }
    if kind(&first)? == "codeBlock" {
        style.clear()
    }
    if a.block == b.block
        && a.leaf == b.leaf
        && (!input.contains('\n') || kind(&first)? == "table")
    {
        let mut result = prefix;
        if !input.is_empty() {
            result.push(marked(input, &style))
        }
        result.extend(suffix);
        set(&mut first, a.leaf, result)?;
        blocks[a.block] = first;
        return Ok(());
    }
    if (kind(&first)? == "table" || kind(&blocks[b.block])? == "table")
        && !(start == 0 && end == v.length)
    {
        return Err(Failure::Invalid);
    }
    if kind(&first)? == "table" {
        first = para(vec![])
    }
    let mut items = prefix;
    let mut new = vec![];
    for (i, line) in input.split('\n').enumerate() {
        if i != 0 {
            set(&mut first, 0, std::mem::take(&mut items))?;
            let next = match kind(&first)? {
                "taskList" => {
                    let mut next = wrap("task", vec![])?;
                    let d = tasks::depth(&first).unwrap();
                    tasks::set_depth(&mut next, d);
                    next
                }
                "bulletList" => wrap("bullet", vec![])?,
                "orderedList" => wrap("number", vec![])?,
                _ => para(vec![]),
            };
            new.push(first);
            first = next
        }
        if !line.is_empty() {
            items.push(marked(line, &style))
        }
    }
    items.extend(suffix);
    set(&mut first, 0, items)?;
    new.push(first);
    blocks.splice(a.block..=b.block, new);
    Ok(())
}

#[derive(Clone)]
struct Revision {
    doc: V,
    caret: usize,
}
struct State {
    current: Revision,
    undo: VecDeque<Revision>,
    redo: Vec<Revision>,
    pending: Option<(usize, Vec<V>)>,
}
impl State {
    fn frame(&self, from: usize, to: usize) -> Result<TreeFrame> {
        let v = project(&self.current.doc)?;
        Ok(TreeFrame {
            document: self.current.doc.to_string(),
            text: v.text,
            runs: v.runs,
            can_undo: !self.undo.is_empty(),
            can_redo: !self.redo.is_empty(),
            caret: self.current.caret.min(v.length) as u32,
            changed_from: from as u32,
            changed_to: to as u32,
        })
    }
    fn commit(&mut self, mut doc: V, old_pos: usize, caret: usize) -> Result<TreeFrame> {
        // Edits spanning block boundaries can remove an ancestor.
        tasks::normalize(doc["content"].as_array_mut().ok_or(Failure::Invalid)?);
        check(&doc)?;
        let a = children(&self.current.doc)?;
        let b = children(&doc)?;
        let start = a.iter().zip(b).take_while(|(x, y)| x == y).count();
        let tail = a[start..]
            .iter()
            .rev()
            .zip(b[start..].iter().rev())
            .take_while(|(x, y)| x == y)
            .count();
        let stop = b.len() - tail;
        if doc != self.current.doc {
            self.current.caret = old_pos;
            std::mem::swap(&mut self.current.doc, &mut doc);
            self.undo.push_back(Revision {
                doc,
                caret: old_pos,
            });
            if self.undo.len() > 80 {
                self.undo.pop_front();
            }
            self.redo.clear();
        }
        self.current.caret = caret;
        self.frame(start, stop)
    }
    fn history(&mut self, undo: bool) -> Result<TreeFrame> {
        self.pending = None;
        if undo {
            if let Some(prev) = self.undo.pop_back() {
                self.redo.push(std::mem::replace(&mut self.current, prev))
            }
        } else if let Some(next) = self.redo.pop() {
            self.undo
                .push_back(std::mem::replace(&mut self.current, next))
        }
        self.frame(0, children(&self.current.doc)?.len())
    }
}
#[derive(uniffi::Object)]
pub struct TreeEditor {
    state: Mutex<State>,
}
#[uniffi::export]
impl TreeEditor {
    #[uniffi::constructor]
    pub fn new(document: String) -> Result<Arc<Self>> {
        let doc = parse(&document)?;
        check(&doc)?;
        Ok(Arc::new(Self {
            state: Mutex::new(State {
                current: Revision { doc, caret: 0 },
                undo: VecDeque::new(),
                redo: vec![],
                pending: None,
            }),
        }))
    }
    pub fn snapshot(&self) -> Result<TreeFrame> {
        let s = self.state.lock().map_err(|_| Failure::Invalid)?;
        s.frame(0, children(&s.current.doc)?.len())
    }
    // Compare scalar boundaries, never split a surrogate pair. The cursor limits
    // prefix matching when adjacent characters carry different formatting.
    pub fn input(&self, text: String, caret: u32) -> Result<TreeFrame> {
        let mut s = self.state.lock().map_err(|_| Failure::Invalid)?;
        let pos = caret as usize;
        let caret_byte = cut(&text, pos)?;
        let v = project(&s.current.doc)?;
        if v.text == text {
            s.current.caret = pos;
            return s.frame(0, 0);
        }
        // The text after the caret is unchanged for typing, paste and deletion.
        // Reserve that suffix first: a Return just before a block separator
        // produces two identical newlines, but only the second is the separator.
        let mut tail = 0;
        let mut end = v.length;
        for (a, b) in v.text.chars().rev().zip(text[caret_byte..].chars().rev()) {
            if a != b {
                break;
            }
            tail += a.len_utf8();
            end -= a.len_utf16();
        }
        let mut prefix = 0;
        let mut start = 0;
        for (a, b) in v.text[..v.text.len() - tail]
            .chars()
            .zip(text[..caret_byte].chars())
        {
            if a != b {
                break;
            }
            start += a.len_utf16();
            prefix += a.len_utf8();
        }
        let insert = &text[prefix..text.len() - tail];
        let mut doc = s.current.doc.clone();
        let pending = s.pending.take().filter(|(p, _)| *p == start);
        replace(
            &mut doc,
            &v,
            start,
            end,
            insert,
            pending.as_ref().map(|(_, m)| m.as_slice()),
        )?;
        if project(&doc)?.text != text {
            return Err(Failure::Invalid);
        }
        if !insert.contains('\n') {
            s.pending = pending.map(|(_, m)| (pos, m))
        }
        s.commit(doc, end, pos)
    }
    pub fn command(
        &self,
        action: String,
        start: u32,
        end: u32,
        value: String,
    ) -> Result<TreeFrame> {
        let mut s = self.state.lock().map_err(|_| Failure::Invalid)?;
        if action == "undo" || action == "redo" {
            return s.history(action == "undo");
        }
        let mut doc = s.current.doc.clone();
        let v = project(&doc)?;
        let (from, to) = (start as usize, end as usize);
        if from > to {
            return Err(Failure::Invalid);
        }
        cut(&v.text, from)?;
        cut(&v.text, to)?;
        let a = v.at(from)?;
        let b = v.at(to)?;
        if matches!(action.as_str(), "pasteLink" | "displayLink" | "removeLink") {
            let block = kind(&doc["content"][a.block])?;
            if a.block != b.block || a.leaf != b.leaf || matches!(block, "codeBlock" | "horizontalRule") {
                return Err(Failure::Invalid);
            }
            let existing = v.runs.iter().find(|run| {
                matches!(run.style.as_str(), "link" | "linkInline" | "linkCard")
                    && run.start == start && run.end == end
            });
            if action != "pasteLink" && existing.is_none() {
                return Err(Failure::Invalid);
            }
            if action == "removeLink" {
                replace(&mut doc, &v, from, to, "", Some(&[]))?;
                s.pending = None;
                return s.commit(doc, to, from);
            }
            let spec = parse(&value)?;
            let href = string(&spec["href"])?;
            let display = string(&spec["display"])?;
            let url = url::Url::parse(href).map_err(|_| Failure::Invalid)?;
            if !matches!(url.scheme(), "http" | "https") || !url.has_host()
                || !url.username().is_empty() || url.password().is_some()
                || href.chars().any(|c| c.is_whitespace() || c.is_control())
                || !matches!(display, "url" | "inline" | "card")
                || (display == "card" && block == "table")
                || (action == "displayLink" && existing.is_none_or(|r| r.value != href))
            {
                return Err(Failure::Invalid);
            }
            let mut mark = json!({"type":"link","attrs":{"href":href}});
            if action == "pasteLink" && display != "url" {
                // The first undo reverses only the automatic presentation.
                let mut raw = doc.clone();
                replace(&mut raw, &v, from, to, href, Some(std::slice::from_ref(&mark)))?;
                s.commit(raw, to, from + units(href))?;
            }
            let label = if display == "url" {
                href
            } else {
                mark["attrs"]["display"] = json!(display);
                spec["title"].as_str().filter(|s| !s.trim().is_empty()
                    && s.len() <= 1024 && !s.contains(['\n', '\r', '\t', ']']))
                    .or(url.host_str()).unwrap_or(href)
            };
            replace(&mut doc, &v, from, to, label, Some(&[mark]))?;
            let pos = from + if display == "url" { units(href) } else { 1 };
            s.pending = None;
            return s.commit(doc, if action == "pasteLink" && display != "url" {
                from + units(href)
            } else { to }, pos);
        }
        if matches!(action.as_str(), "codeNewline" | "codeReplace") {
            let text = (action == "codeReplace").then_some(value.as_str());
            let caret = edit_code(&mut doc, &v, from, to, text)?;
            s.pending = None;
            return s.commit(doc, to, caret);
        }
        // Replace the trigger and insert the component in a single history entry.
        if let Some(op) = action.strip_prefix("component:") {
            if a.block != b.block
                || ((from != to || matches!(op, "reference" | "inline"))
                    && matches!(
                        kind(&doc["content"][a.block])?,
                        "table" | "codeBlock" | "horizontalRule"
                    ))
            {
                return Err(Failure::Invalid);
            }
            if op == "reference" {
                let (id, title) = value.split_once('\n').ok_or(Failure::Invalid)?;
                let uuid = Uuid::parse_str(id).map_err(|_| Failure::Invalid)?;
                if title.trim().is_empty() || title.contains(['\n', '\r']) {
                    return Err(Failure::Invalid);
                }
                let link = json!({"type":"link","attrs":{"href":format!("inkblot://note/{uuid}")}});
                let label = format!("@{title}");
                replace(&mut doc, &v, from, to, &label, Some(&[link]))?;
                let pos = from + units(&label);
                let result = s.commit(doc, to, pos)?;
                s.pending = Some((pos, vec![]));
                return Ok(result);
            }
            if from != to {
                replace(&mut doc, &v, from, to, "", Some(&[]))?;
            }
            if op == "inline" {
                let result = s.commit(doc, to, from)?;
                s.pending = Some((from, vec![json!({"type":"code"})]));
                return Ok(result);
            }
            let blocks = doc["content"].as_array_mut().ok_or(Failure::Invalid)?;
            // Only a blank paragraph is a placeholder. Keep structured blocks,
            // including an empty table or code block, completely intact.
            let current = &blocks[a.block];
            let empty = kind(current)? == "paragraph"
                && children(current)?
                    .iter()
                    .all(|t| t["text"].as_str().is_some_and(|s| s.trim().is_empty()));
            let node = if op == "task" {
                let mut task = wrap("task", vec![])?;
                tasks::set_depth(&mut task, tasks::depth(current).unwrap_or(0));
                task
            } else if op == "table" {
                blank_table()
            } else {
                wrap(op, vec![])?
            };
            let target = a.block + usize::from(!empty);
            if empty {
                blocks[target] = node;
            } else {
                blocks.insert(target, node);
            }
            let pos = project(&doc)?
                .sites
                .iter()
                .find(|site| site.block == target)
                .ok_or(Failure::Invalid)?
                .lo;
            s.pending = None;
            return s.commit(doc, to, pos);
        }
        let mut caret = from;
        let blocks = doc["content"].as_array_mut().unwrap();
        let index = a.block;
        let op = action.as_str();
        if matches!(
            op,
            "bold" | "italic" | "underline" | "strike" | "highlight" | "code" | "link"
        ) {
            let mut mark = json!({"type":op});
            if op == "link" {
                let url = url::Url::parse(&value).map_err(|_| Failure::Invalid)?;
                if !matches!(url.scheme(), "http" | "https" | "mailto") {
                    return Err(Failure::Invalid);
                }
                mark["attrs"] = json!({"href":value})
            }
            if from == to {
                let (l, r) = split(children(leaves(&blocks[index])?[a.leaf].0)?, from - a.lo)?;
                let mut ms = s
                    .pending
                    .take()
                    .filter(|(at, _)| *at == from)
                    .map(|(_, m)| m)
                    .unwrap_or_else(|| l.last().or(r.first()).map(marks).unwrap_or_default());
                ms.retain(|m| preview_style(m).is_none());
                let remove = ms.contains(&mark);
                toggle(&mut ms, &mark, remove);
                s.pending = Some((from, ms));
                s.current.caret = from;
                return s.frame(index, index + 1);
            }
            let mut edits = vec![];
            for site in &v.sites {
                if site.hi <= from || site.lo >= to || blocks[site.block]["type"] == "codeBlock" {
                    continue;
                }
                let leaf = leaves(&blocks[site.block])?[site.leaf].0;
                let (before, right) = split(children(leaf)?, from.saturating_sub(site.lo))?;
                let (middle, after) = split(&right, to.min(site.hi) - from.max(site.lo))?;
                edits.push((*site, before, middle, after))
            }
            let remove = edits
                .iter()
                .all(|(_, _, m, _)| m.iter().all(|t| marks(t).contains(&mark)));
            for (site, mut before, middle, after) in edits {
                for t in middle {
                    let mut ms = marks(&t);
                    toggle(&mut ms, &mark, remove);
                    before.push(marked(string(&t["text"])?, &ms))
                }
                before.extend(after);
                set(&mut blocks[site.block], site.leaf, before)?
            }
            caret = to
        } else {
            match op {
                "codeLanguage" => {
                    if kind(&blocks[index])? != "codeBlock"
                        || value.len() > 48
                        || !value
                            .bytes()
                            .all(|c| c.is_ascii_alphanumeric() || b"_+.#-".contains(&c))
                    {
                        return Err(Failure::Invalid);
                    }
                    blocks[index]["attrs"]["language"] = json!(value);
                }
                "toggleCodeBlock" => {
                    let selected = &blocks[index..=b.block];
                    if selected.iter().any(|block| block["type"] == "table") {
                        return Err(Failure::Invalid);
                    }
                    // One code block owns its internal newlines. Unwrap it back
                    // into separate paragraphs without parsing the code as Markdown.
                    let start = cut(&v.text, a.lo)?;
                    let end = cut(&v.text, b.hi)?;
                    let mut text = v.text[start..end].to_owned();
                    for r in v.runs.iter().rev().filter(|r| matches!(r.style.as_str(), "linkCard" | "linkInline")
                        && r.start as usize >= a.lo && r.end as usize <= b.hi) {
                        let lo = cut(&v.text, r.start as usize)? - start;
                        let hi = cut(&v.text, r.end as usize)? - start;
                        text.replace_range(lo..hi, &r.value);
                    }
                    let items = |s: &str| {
                        if s.is_empty() {
                            vec![]
                        } else {
                            vec![marked(s, &[])]
                        }
                    };
                    let replacement = if selected.iter().all(|block| block["type"] == "codeBlock") {
                        text.split('\n').map(|line| para(items(line))).collect()
                    } else {
                        vec![wrap("codeBlock", items(&text))?]
                    };
                    blocks.splice(index..=b.block, replacement);
                    caret = to;
                }
                "up" | "down" => {
                    let other = tasks::move_block(blocks, index, op == "up");
                    caret = project(&doc)?
                        .sites
                        .iter()
                        .find(|x| x.block == other)
                        .ok_or(Failure::Invalid)?
                        .lo;
                }
                "indentTask" | "outdentTask" => {
                    // A selection ending just after a newline excludes the next row.
                    let last = b.block - usize::from(to > from && to == b.lo && b.block > index);
                    tasks::shift(blocks, index, last, op == "indentTask");
                }
                "exitTask" if kind(&blocks[index])? == "taskList" && a.lo == a.hi => {
                    if tasks::depth(&blocks[index]) == Some(0) {
                        blocks[index] = para(vec![]);
                    } else {
                        tasks::shift(blocks, index, index, false);
                    }
                }
                "deleteBlock" => {
                    tasks::promote_children(blocks, index);
                    blocks.remove(index);
                    if blocks.is_empty() {
                        blocks.push(para(vec![]))
                    }
                }
                "insert" | "table" => {
                    let node = if op == "table" {
                        blank_table()
                    } else {
                        para(vec![])
                    };
                    let i = if blocks[index]["type"] == "paragraph" && a.lo == a.hi && op == "table"
                    {
                        blocks[index] = node;
                        index
                    } else {
                        blocks.insert(index + 1, node);
                        index + 1
                    };
                    caret = project(&doc)?
                        .sites
                        .iter()
                        .find(|x| x.block == i)
                        .ok_or(Failure::Invalid)?
                        .lo
                }
                "addRow" | "addColumn" | "rowAbove" | "rowBelow" | "columnLeft" | "columnRight"
                | "deleteRow" | "deleteColumn"
                    if kind(&blocks[index])? == "table" =>
                {
                    if a.block != b.block {
                        return Err(Failure::Invalid);
                    }
                    let leaf = edit_table(&mut blocks[index], a.leaf, op)?;
                    caret = project(&doc)?
                        .sites
                        .iter()
                        .find(|site| site.block == index && site.leaf == leaf)
                        .ok_or(Failure::Invalid)?
                        .lo;
                }
                "toggle" | "task" if kind(&blocks[index])? == "taskList" => {
                    let flag = &mut blocks[index]["content"][0]["attrs"]["checked"];
                    *flag = json!(*flag != true)
                }
                "uncheck" => {
                    for block in blocks {
                        if block["type"] == "taskList" {
                            block["content"][0]["attrs"]["checked"] = json!(false)
                        }
                    }
                }
                _ => {
                    for block in &mut blocks[index..=b.block] {
                        if block["type"] == "table" {
                            return Err(Failure::Invalid);
                        }
                        let content = children(leaves(block)?[0].0)?.to_vec();
                        *block = wrap(op, content)?
                    }
                }
            }
        }
        s.pending = None;
        s.commit(doc, from, caret)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn reference_boundaries_and_invalid_targets() {
        let e = TreeEditor::new(document::encode("@q").to_string()).unwrap();
        for value in [
            "bad\nTitle",
            "missing",
            "00000000-0000-0000-0000-000000000001\n",
        ] {
            assert!(e
                .command("component:reference".into(), 0, 2, value.into())
                .is_err());
            assert_eq!(e.snapshot().unwrap().text, "@q");
        }
        let frame = e
            .command(
                "component:reference".into(),
                0,
                2,
                "00000000-0000-0000-0000-000000000001\nNote".into(),
            )
            .unwrap();
        for (text, pos, start) in [("@Note!", 6, 0), ("!@Note", 1, 1)] {
            let reopened = TreeEditor::new(frame.document.clone()).unwrap();
            let edited = reopened.input(text.to_string(), pos).unwrap();
            assert!(edited
                .runs
                .iter()
                .any(|r| r.style == "link" && r.start == start && r.end == start + 5));
        }
    }

    #[test]
    fn code_input_before_separator_stays_in_the_same_block() {
        for text in ["", "🌱", "한글", "a\n", "a\n\n", "a\nb"] {
            for tail in ["", "\n", "\nnext", "\n\nnext", "\n- [ ] task", "\n\x60\x60\x60js\nfoo\n\x60\x60\x60"] {
                let original = document::encode(&format!("pre\n\x60\x60\x60rust\n{text}\n\x60\x60\x60{tail}"));
                let editor = TreeEditor::new(original.to_string()).unwrap();
                let before = editor.snapshot().unwrap();
                let end = before.runs.iter().find(|r| r.style == "codeBlock").unwrap().end;
                let mut changed = before.text.clone();
                changed.insert(cut(&changed, end as usize).unwrap(), '\n');
                let frame = editor.input(changed, end + 1).unwrap();
                let mut expected = original.clone();
                expected["content"][1]["content"] = json!([marked(&format!("{text}\n"), &[])]);
                assert_eq!(parse(&frame.document).unwrap(), expected);
                assert_eq!(frame.caret, end + 1);
                assert_eq!(parse(&editor.input(before.text, end).unwrap().document).unwrap(), original);
            }
        }
    }

    #[test]
    fn code_selection_and_history() {
        let doc = document::encode("\x60\x60\x60swift\n🌱{}\n\x60\x60\x60\nafter");
        let e = TreeEditor::new(doc.to_string()).unwrap();
        let cmd = |op: &str, from, to, value: &str| e.command(op.into(), from, to, value.into());
        assert!(cmd("codeNewline", 1, 1, "").is_err()); // surrogate pair
        assert!(cmd("codeReplace", 0, 5, "bad").is_err()); // crosses block boundary
        assert!(cmd("codeNewline", 6, 6, "").is_err()); // outside code
        assert_eq!(parse(&e.snapshot().unwrap().document).unwrap(), doc);
        let expanded = cmd("codeNewline", 3, 3, "").unwrap();
        assert_eq!(expanded.text, "🌱{\n}\nafter");
        assert_eq!(expanded.caret, 4);
        let replaced = cmd("codeReplace", 2, 5, "가\n나\n").unwrap();
        assert_eq!(replaced.text, "🌱가\n나\n\nafter");
        assert_eq!(replaced.caret, 6);
        assert_eq!(cmd("undo", 0, 0, "").unwrap().document, expanded.document);
        assert_eq!(cmd("redo", 0, 0, "").unwrap().document, replaced.document);
    }

    #[test]
    fn code_newline_uses_existing_indentation_and_line_ending() {
        for (src, expected) in [
            ("  a", "  a\n  "),
            ("def f():", "def f():\n"),
            ("if ready {", "if ready {\n"),
            ("  if ready {", "  if ready {\n  "),
            ("call(", "call(\n"),
            ("items[", "items[\n"),
            ("a\r\n\tb", "a\r\n\tb\r\n\t"),
        ] {
            let mut doc = document::encode("\x60\x60\x60python\nx\n\x60\x60\x60\nnext");
            doc["content"][0]["content"][0]["text"] = json!(src);
            let e = TreeEditor::new(doc.to_string()).unwrap();
            let at = units(src) as u32;
            let frame = e.command("codeNewline".into(), at, at, String::new()).unwrap();
            assert_eq!(frame.text, format!("{expected}\nnext"));
            assert_eq!(frame.caret as usize, units(expected));
        }
    }

    #[test]
    fn multiline_code_toggle() {
        let source = "앞\n한🌱\n\n  let x = 1\n뒤";
        let e = TreeEditor::new(document::encode(source).to_string()).unwrap();
        let cmd = |op: &str, end| e.command(op.into(), 2, end, String::new()).unwrap();
        let last = units(source) as u32 - 2;
        let inline = cmd("code", 5);
        assert!(inline.runs.iter().any(|r| r.style == "code" && r.end == 5));
        let block = cmd("toggleCodeBlock", last);
        assert_eq!(block.text, source);
        assert_eq!(
            block.runs.iter().filter(|r| r.style == "codeBlock").count(),
            1
        );
        assert!(!block.runs.iter().any(|r| r.style == "code"));
        let rust = e
            .command("codeLanguage".into(), 2, 2, "rust".into())
            .unwrap();
        assert!(rust
            .runs
            .iter()
            .any(|r| r.style == "codeBlock" && r.value == "rust"));
        assert!(e
            .command("codeLanguage".into(), 2, 2, "bad\n".into())
            .is_err());
        assert_eq!(cmd("undo", 2).document, block.document);
        let plain = cmd("toggleCodeBlock", 2);
        assert_eq!(plain.text, source);
        assert_eq!(plain.runs.len(), 5);
        assert_eq!(cmd("undo", 2).document, block.document);
        assert_eq!(cmd("undo", 2).document, inline.document);
        assert_eq!(cmd("redo", 2).document, block.document);
    }

    #[test]
    fn tree_operations() {
        let e = TreeEditor::new(document::encode("한글🌿\n둘째").to_string()).unwrap();
        let cmd = |op: &str, s, t| e.command(op.into(), s, t, String::new()).unwrap();
        assert!(e.command("bold".into(), 0, 3, "".into()).is_err());
        let marked = cmd("bold", 0, 4);
        assert!(marked.document.contains("bold"));
        assert_eq!(cmd("task", 0, 0).text, "한글🌿\n둘째");
        assert!(cmd("toggle", 0, 0).document.contains("\"checked\":true"));
        assert_eq!(cmd("down", 0, 0).text, "둘째\n한글🌿");
        assert_eq!(cmd("undo", 0, 0).text, "한글🌿\n둘째");
        assert_eq!(cmd("redo", 0, 0).text, "둘째\n한글🌿");
        assert_eq!(cmd("deleteBlock", 0, 0).text, "한글🌿");
        let f = e.input("한글🌿!\n새".into(), 7).unwrap();
        assert!(f.document.contains("bold"));
        assert!(f.document.contains("taskList"));
        let table = cmd("table", 7, 7);
        assert!(table.document.contains("tableCell"));
        let mut pos = table.text;
        pos.insert_str(pos.find('\t').unwrap(), "cell");
        assert!(e.input(pos, 12).unwrap().document.contains("cell"));
    }
}

#[cfg(test)]
mod smart_link_tests {
    use super::*;
    const URL: &str = "https://example.com/a?q=1&lang=ko";
    fn edit(text: &str) -> Arc<TreeEditor> {
        TreeEditor::new(document::encode(text).to_string()).unwrap()
    }
    fn spec(display: &str) -> String {
        json!({"href":URL,"display":display,"title":"예시 문서 🌱"}).to_string()
    }

    #[test]
    fn smart_link_paste_undo_and_persistence() {
        for display in ["inline", "card"] {
            let e = edit("앞🌱 뒤");
            let pasted = e.command("pasteLink".into(), 3, 3, spec(display)).unwrap();
            assert_eq!(pasted.text, "앞🌱\u{fffc} 뒤");
            assert_eq!(pasted.caret, 4);
            let doc = parse(&pasted.document).unwrap();
            assert_eq!(plain(&doc).unwrap(), "앞🌱예시 문서 🌱 뒤");
            assert_eq!(document::decode(&doc).unwrap(), format!("앞🌱[예시 문서 🌱]({URL}) 뒤"));
            let reopened = TreeEditor::new(pasted.document.clone()).unwrap();
            assert_eq!(reopened.snapshot().unwrap().text, pasted.text);
            let next = reopened.input("앞🌱\u{fffc}한글 뒤".into(), 6).unwrap();
            assert_eq!(next.runs.iter().filter(|r| r.value == URL).count(), 1);
            assert_eq!(reopened.input("앞🌱한글 뒤".into(), 3).unwrap().text, "앞🌱한글 뒤");
            let raw = e.command("undo".into(), 0, 0, "".into()).unwrap();
            assert_eq!(raw.text, format!("앞🌱{URL} 뒤"));
            assert_eq!(e.command("undo".into(), 0, 0, "".into()).unwrap().text, "앞🌱 뒤");
            e.command("redo".into(), 0, 0, "".into()).unwrap();
            assert_eq!(e.command("redo".into(), 0, 0, "".into()).unwrap().document, pasted.document);
        }
    }

    #[test]
    fn smart_link_formats_adjacent_and_code_conversion() {
        let e = edit("a");
        e.command("pasteLink".into(), 0, 1, spec("card")).unwrap();
        let next = e.command("pasteLink".into(), 1, 1, spec("inline")).unwrap();
        assert_eq!(next.text, "\u{fffc}\u{fffc}");
        let raw = e.command("displayLink".into(), 0, 1, spec("url")).unwrap();
        assert_eq!(raw.text, format!("{URL}\u{fffc}"));
        assert!(e.command("displayLink".into(), 0, 1, spec("card")).is_err());
        let left = e.command("removeLink".into(), 0, URL.len() as u32, "".into()).unwrap();
        assert_eq!(left.text, "\u{fffc}");
        let code = e.command("toggleCodeBlock".into(), 0, 1, "".into()).unwrap();
        assert_eq!(code.text, URL);
        assert_eq!(code.runs.iter().filter(|r| r.style == "codeBlock").count(), 1);
    }

    #[test]
    fn smart_link_rejects_invalid_edits() {
        for url in ["file:///tmp", "javascript:alert(1)", "https://a:b@example.org", "a b", "mailto:a@b.com"] {
            let e = edit("");
            let value = json!({"href":url,"display":"card"}).to_string();
            assert!(e.command("pasteLink".into(), 0, 0, value).is_err());
            assert!(!e.snapshot().unwrap().can_undo);
        }
        for (body, end) in [("\x60\x60\x60\nx\n\x60\x60\x60",0), ("| X | Y |\n| --- | --- |",0), ("a\nb",2)] {
            let e = edit(body);
            assert!(e.command("pasteLink".into(), 0, end, spec("card")).is_err());
            assert!(!e.snapshot().unwrap().can_undo);
        }
    }
}
