use super::*;
use regex::Regex;
use std::sync::LazyLock;

static SPAN: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"\*\*([^*]+)\*\*|~~([^~]+)~~|<u>([^<]+)</u>|\x60([^\x60]+)\x60|\*([^*]+)\*|\[([^\]]+)\]\(([^)]+)\)").unwrap()
});
static NUMBER: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^([1-9][0-9]{0,8})\. (.*)$").unwrap());
fn text(s: &str) -> V {
    json!({"type":"text","text":s})
}
fn inline(s: &str) -> Vec<V> {
    let mut nodes = vec![];
    let mut at = 0;
    for cap in SPAN.captures_iter(s) {
        let full = cap.get(0).unwrap();
        if at < full.start() {
            nodes.push(text(&s[at..full.start()]));
        }
        for (i, name) in ["bold", "strike", "underline", "code", "italic", "link"]
            .iter()
            .enumerate()
        {
            if let Some(m) = cap.get(i + 1) {
                let mut mark = json!({"type":name});
                if *name == "link" {
                    mark["attrs"] = json!({"href":&cap[7]});
                }
                nodes.push(json!({"type":"text","marks":[mark],"text":m.as_str()}));
                break;
            }
        }
        at = full.end();
    }
    if at < s.len() {
        nodes.push(text(&s[at..]));
    }
    nodes
}
fn paragraph(s: &str) -> V {
    json!({"type":"paragraph","content":inline(s)})
}
fn line(s: &str) -> V {
    if s.starts_with(":::inkblot-block ") || s.starts_with("![") {
        return json!({"type":"paragraph","content":[text(s)]});
    }
    let level = s.bytes().take_while(|b| *b == b'#').count();
    if (1..=6).contains(&level) && s[level..].starts_with(' ') {
        return json!({"type":"heading","attrs":{"level":level},"content":inline(&s[level+1..])});
    }
    if let Some(rest) = s.strip_prefix("> ") {
        return json!({"type":"blockquote","content":[paragraph(rest)]});
    }
    if s.starts_with("- [x] ") || s.starts_with("- [ ] ") {
        return json!({"type":"taskList","content":[{"type":"taskItem","attrs":{"checked":s.starts_with("- [x] ")},"content":[paragraph(&s[6..])]}]});
    }
    if let Some(rest) = s.strip_prefix("- ") {
        return json!({"type":"bulletList","content":[{"type":"listItem","content":[paragraph(rest)]}]});
    }
    if let Some(c) = NUMBER.captures(s) {
        return json!({"type":"orderedList","attrs":{"start":c[1].parse::<u32>().unwrap()},"content":[{"type":"listItem","content":[paragraph(&c[2])]}]});
    }
    if s == "---" {
        return json!({"type":"horizontalRule"});
    }
    paragraph(s)
}
pub fn encode(s: &str) -> V {
    let mut blocks = Vec::new();
    let lines: Vec<_> = s.split('\n').collect();
    let mut i = 0;
    while i < lines.len() {
        if lines[i].starts_with("| ") {
            if let Some((node, used)) = table(&lines[i..]) {
                blocks.push(node);
                i += used;
                continue;
            }
        }
        let row = lines[i];
        i += 1;
        if let Some(lang) = row.strip_prefix("```") {
            if let Some(end) = lines[i..].iter().position(|l| *l == "```") {
                let code = lines[i..i + end].join("\n");
                i += end + 1;
                let content = if code.is_empty() {
                    vec![]
                } else {
                    vec![text(&code)]
                };
                let block = json!({"type":"codeBlock","attrs":{"language":lang},"content":content});
                if end == 0 {
                    blocks.push(line(row));
                    blocks.push(line("```"))
                } else {
                    blocks.push(block)
                }
                continue;
            }
        }
        let trimmed = row.trim_start_matches([' ', '\t']);
        if trimmed.len() < row.len() && (trimmed.starts_with("- [x] ") || trimmed.starts_with("- [ ] ")) {
            if let Some(parent) = blocks.last().and_then(tasks::depth) {
                let spaces: usize = row[..row.len() - trimmed.len()].bytes()
                    .map(|c| if c == b'\t' { 2 } else { 1 }).sum();
                if spaces % 2 == 0 {
                    let mut task = line(trimmed);
                    tasks::set_depth(&mut task, (spaces / 2).min(parent + 1).min(tasks::MAX_DEPTH));
                    blocks.push(task);
                    continue;
                }
            }
        }
        blocks.push(line(row))
    }
    json!({"type":"doc","content":blocks})
}

fn render(node: &V) -> Result<String> {
    let kind = string(&node["type"])?;
    let children = match node.get("content") {
        Some(v) => array(v)?.as_slice(),
        None => &[],
    };
    let join = |sep: &str| -> Result<String> {
        Ok(children
            .iter()
            .map(render)
            .collect::<Result<Vec<_>>>()?
            .join(sep))
    };
    let a = &node["attrs"];
    Ok(match kind {
        "doc" if !children.is_empty() => join("\n")?,
        "table" if !children.is_empty() => {
            let mut rows = vec![];
            for (index, row) in children.iter().enumerate() {
                rows.push(render(row)?);
                if index == 0 {
                    rows.push(format!(
                        "| {} |",
                        vec!["---"; array(&row["content"])?.len()].join(" | ")
                    ))
                }
            }
            rows.join("\n")
        }
        "tableRow" => format!("| {} |", join(" | ")?),
        "tableCell" | "tableHeader" => join("")?,
        "paragraph" => join("")?,
        "heading" => {
            let n = a["level"]
                .as_u64()
                .filter(|n| (1..=6).contains(n))
                .ok_or(Failure::Invalid)?;
            format!("{} {}", "#".repeat(n as usize), join("")?)
        }
        "text" => {
            let mut t = string(&node["text"])?.to_owned();
            if t.is_empty() {
                return Err(Failure::Invalid);
            }
            if let Some(marks) = node.get("marks") {
                for mark in array(marks)? {
                    t = match string(&mark["type"])? {
                        "bold" => format!("**{t}**"),
                        "italic" => format!("*{t}*"),
                        "strike" => format!("~~{t}~~"),
                        "underline" => format!("<u>{t}</u>"),
                        "highlight" => format!("=={t}=="),
                        "code" => format!("`{t}`"),
                        "link" => format!("[{t}]({})", string(&mark["attrs"]["href"])?),
                        _ => return Err(Failure::Invalid),
                    }
                }
            }
            t
        }
        "horizontalRule" => "---".into(),
        "codeBlock" => format!(
            "```{}\n{}\n```",
            a["language"].as_str().unwrap_or(""),
            join("")?
        ),
        "blockquote" => format!("> {}", join("\n> ")?),
        "listItem" | "taskItem" => join("\n")?,
        "taskList" | "bulletList" | "orderedList" => {
            let mut rows = vec![];
            for (i, item) in children.iter().enumerate() {
                let prefix = match kind {
                    "taskList" => {
                        let d = item["attrs"]["depth"].as_u64().unwrap_or(0) as usize;
                        if d > tasks::MAX_DEPTH { return Err(Failure::Invalid); }
                        let mark = if item["attrs"]["checked"] == true { "x" } else { " " };
                        format!("{}- [{mark}] ", "  ".repeat(d))
                    }
                    "orderedList" => format!(
                        "{}. ",
                        a["start"].as_u64().unwrap_or(1).saturating_add(i as u64)
                    ),
                    _ => "- ".into(),
                };
                rows.push(prefix + &render(item)?);
            }
            rows.join("\n")
        }
        _ => return Err(Failure::Invalid),
    })
}
pub fn decode(doc: &V) -> Result<String> {
    if doc["type"] != "doc" {
        return Err(Failure::Invalid);
    }
    render(doc)
}

// Canonical pipe tables become Tiptap table nodes. Noncanonical whitespace, escaped
// pipes and embedded Inkblot grids must round-trip byte-for-byte, so stay literal.
fn table(lines: &[&str]) -> Option<(V, usize)> {
    fn cells(row: &str) -> Option<Vec<&str>> {
        let raw = row.strip_prefix("| ")?.strip_suffix(" |")?;
        let parts: Vec<_> = raw.split(" | ").collect();
        (!parts.iter().any(|s| s.contains('|'))).then_some(parts)
    }
    let headers = cells(lines.first()?)?;
    if cells(lines.get(1)?)? != vec!["---"; headers.len()] {
        return None;
    }
    let mut rows = vec![];
    let mut used = 2;
    for (i, l) in lines.iter().enumerate() {
        if i == 1 {
            continue;
        }
        let Some(values) = cells(l) else { break };
        if values.len() != headers.len() {
            break;
        }
        let kind = if i == 0 { "tableHeader" } else { "tableCell" };
        let cols: Vec<_> = values
            .iter()
            .map(|v| json!({"type":kind,"content":[paragraph(v)]}))
            .collect();
        rows.push(json!({"type":"tableRow","content":cols}));
        used = i + 1;
    }
    Some((json!({"type":"table","content":rows}), used.max(2)))
}
