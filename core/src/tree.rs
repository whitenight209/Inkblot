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
    for block in children(doc)? {
        let k = kind(block)?;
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
fn project(doc: &V) -> Result<View> {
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
                v.put(string(&t["text"])?);
                if let Some(ms) = t.get("marks") {
                    for m in array(ms)? {
                        v.run(
                            at,
                            kind(m)?,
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
            _ => String::new(),
        };
        v.run(start, kind(b)?, label)
    }
    Ok(v)
}
pub fn plain(doc: &V) -> Result<String> {
    Ok(project(doc)?.text)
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
        let end = pos + units(s);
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
            if prev["marks"] == t["marks"] {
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
    }
    if kind(&first)? == "codeBlock" {
        style.clear()
    }
    if a.block == b.block
        && a.leaf == b.leaf
        && (!input.contains('\n') || matches!(kind(&first)?, "codeBlock" | "table"))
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
                "taskList" => wrap("task", vec![])?,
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
        cut(&text, pos)?;
        let v = project(&s.current.doc)?;
        if v.text == text {
            s.current.caret = pos;
            return s.frame(0, 0);
        }
        let mut prefix = 0;
        let mut start = 0;
        for (a, b) in v.text.chars().zip(text.chars()) {
            if a != b || start + a.len_utf16() > pos {
                break;
            }
            start += a.len_utf16();
            prefix += a.len_utf8();
        }
        let mut tail = 0;
        let mut end = v.length;
        for (a, b) in v.text[prefix..]
            .chars()
            .rev()
            .zip(text[prefix..].chars().rev())
        {
            if a != b {
                break;
            }
            tail += a.len_utf8();
            end -= a.len_utf16()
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
        if plain(&doc)? != text {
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
                "up" | "down" => {
                    let other = if op == "up" {
                        index.saturating_sub(1)
                    } else {
                        (index + 1).min(blocks.len() - 1)
                    };
                    blocks.swap(index, other);
                    caret = project(&doc)?
                        .sites
                        .iter()
                        .find(|x| x.block == other)
                        .ok_or(Failure::Invalid)?
                        .lo;
                }
                "deleteBlock" => {
                    blocks.remove(index);
                    if blocks.is_empty() {
                        blocks.push(para(vec![]))
                    }
                }
                "insert" | "table" => {
                    let node = if op == "table" {
                        let cell = |kind: &str| json!({"type":kind,"content":[para(vec![])]});
                        let row = |kind: &str| json!({"type":"tableRow","content":[cell(kind),cell(kind)]});
                        json!({"type":"table","content":[row("tableHeader"),row("tableCell")]})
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
                "addRow" | "addColumn" if kind(&blocks[index])? == "table" => {
                    let rows = blocks[index]["content"].as_array_mut().unwrap();
                    if op == "addRow" {
                        let count = children(&rows[0])?.len();
                        rows.push(json!({"type":"tableRow","content":vec![json!({"type":"tableCell","content":[para(vec![])]});count]}))
                    } else {
                        for (i, row) in rows.iter_mut().enumerate() {
                            row["content"].as_array_mut().unwrap().push(json!({"type":if i==0{"tableHeader"}else{"tableCell"},"content":[para(vec![])]}))
                        }
                    }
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
