use scraper::{Html, Selector};
use std::collections::HashMap;

fn is_full_document(html: &str) -> bool {
    let head: String = html.trim_start().chars().take(256).collect();
    let low = head.to_ascii_lowercase();
    low.starts_with("<!doctype")
        || low.starts_with("<html")
        || low.contains("<html ")
        || low.contains("<html>")
}

/// HTML5 fragment parsing drops bare table tags (`<tr>`, `<td>`, `<th>`, `<tbody>`, etc.) unless
/// wrapped in their required table parent context. Returns `(wrapped_html, depth_to_target_element)`.
fn wrap_table_fragment(src: &str) -> Option<(String, usize)> {
    let t = src.trim_start();
    if !t.starts_with('<') {
        return None;
    }
    let tag: String = t[1..]
        .chars()
        .take_while(|c| c.is_ascii_alphanumeric())
        .collect::<String>()
        .to_ascii_lowercase();
    match tag.as_str() {
        "tr" => Some((format!("<table><tbody>{}</tbody></table>", src), 2)),
        "td" | "th" => Some((format!("<table><tbody><tr>{}</tr></tbody></table>", src), 3)),
        "tbody" | "thead" | "tfoot" | "caption" | "colgroup" => Some((format!("<table>{}</table>", src), 1)),
        "col" => Some((format!("<table><colgroup>{}</colgroup></table>", src), 2)),
        _ => None,
    }
}

fn descend_first_element<'a>(
    mut el: scraper::ElementRef<'a>,
    depth: usize,
) -> Option<scraper::ElementRef<'a>> {
    for _ in 0..depth {
        let mut next = None;
        for child in el.children() {
            if let Some(child_el) = scraper::ElementRef::wrap(child) {
                next = Some(child_el);
                break;
            }
        }
        el = next?;
    }
    Some(el)
}

/// Per-call HTML DOM handle table backing `host.html.parse` / `select` / `text` / `attr`.
#[derive(Default)]
pub struct HtmlSession {
    next_id: i64,
    nodes: HashMap<i64, String>,
}

impl HtmlSession {
    pub fn reset(&mut self) {
        self.next_id = 0;
        self.nodes.clear();
    }

    pub fn parse(&mut self, html: &str) -> i64 {
        self.next_id += 1;
        let id = self.next_id;
        // Canonicalize parsed HTML using html5ever so child `el.html()` strings match substrings of root `outerHtml()`.
        let canonical = if is_full_document(html) {
            Html::parse_document(html).html()
        } else if let Some((wrapped, depth)) = wrap_table_fragment(html) {
            let doc = Html::parse_fragment(&wrapped);
            descend_first_element(doc.root_element(), depth + 1)
                .map(|el| el.html())
                .unwrap_or_else(|| html.to_string())
        } else {
            let frag = Html::parse_fragment(html).root_element().inner_html();
            if frag.is_empty() && !html.trim().is_empty() {
                html.to_string()
            } else {
                frag
            }
        };
        self.nodes.insert(id, canonical);
        id
    }

    pub fn select(&mut self, id: i64, query: &str, first: bool) -> Result<Vec<i64>, String> {
        let Some(src) = self.nodes.get(&id).cloned() else {
            return Ok(Vec::new());
        };
        let selector = Selector::parse(query).map_err(|_| format!("CSS 选择器无效：{}", query))?;
        let mut out = Vec::new();
        if is_full_document(&src) {
            let doc = Html::parse_document(&src);
            for el in doc.select(&selector) {
                self.next_id += 1;
                let nid = self.next_id;
                self.nodes.insert(nid, el.html());
                out.push(nid);
                if first {
                    break;
                }
            }
        } else if let Some((wrapped, depth)) = wrap_table_fragment(&src) {
            let doc = Html::parse_fragment(&wrapped);
            if let Some(root_el) = descend_first_element(doc.root_element(), depth + 1) {
                if selector.matches(&root_el) {
                    self.next_id += 1;
                    let nid = self.next_id;
                    self.nodes.insert(nid, root_el.html());
                    out.push(nid);
                    if first {
                        return Ok(out);
                    }
                }
                for el in root_el.select(&selector) {
                    self.next_id += 1;
                    let nid = self.next_id;
                    self.nodes.insert(nid, el.html());
                    out.push(nid);
                    if first {
                        break;
                    }
                }
            }
        } else {
            let doc = Html::parse_fragment(&src);
            for el in doc.select(&selector) {
                self.next_id += 1;
                let nid = self.next_id;
                self.nodes.insert(nid, el.html());
                out.push(nid);
                if first {
                    break;
                }
            }
        }
        Ok(out)
    }

    pub fn text(&self, id: i64) -> String {
        let Some(src) = self.nodes.get(&id) else {
            return String::new();
        };
        if let Some((wrapped, depth)) = wrap_table_fragment(src) {
            let doc = Html::parse_fragment(&wrapped);
            if let Some(el) = descend_first_element(doc.root_element(), depth + 1) {
                return el.text().collect::<Vec<_>>().join("").trim().to_string();
            }
        }
        let doc = Html::parse_fragment(src);
        doc.root_element()
            .text()
            .collect::<Vec<_>>()
            .join("")
            .trim()
            .to_string()
    }

    pub fn html(&self, id: i64, outer: bool) -> String {
        let Some(src) = self.nodes.get(&id) else {
            return String::new();
        };
        if outer {
            return src.clone();
        }
        if let Some((wrapped, depth)) = wrap_table_fragment(src) {
            let doc = Html::parse_fragment(&wrapped);
            if let Some(el) = descend_first_element(doc.root_element(), depth + 1) {
                return el.inner_html();
            }
        }
        let doc = Html::parse_fragment(src);
        if let Some(child) = doc.root_element().first_child() {
            if let Some(el) = scraper::ElementRef::wrap(child) {
                return el.inner_html();
            }
        }
        src.clone()
    }

    pub fn attr(&self, id: i64, name: &str) -> Option<String> {
        let src = self.nodes.get(&id)?;
        if let Some((wrapped, depth)) = wrap_table_fragment(src) {
            let doc = Html::parse_fragment(&wrapped);
            if let Some(el) = descend_first_element(doc.root_element(), depth + 1) {
                return el.value().attr(name).map(|v| v.to_string());
            }
        }
        let doc = Html::parse_fragment(src);
        if let Some(child) = doc.root_element().first_child() {
            if let Some(el) = scraper::ElementRef::wrap(child) {
                return el.value().attr(name).map(|v| v.to_string());
            }
        }
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_full_doc_outer_html_canonical_substring_match() {
        let raw = r#"<!doctype html><html><body><div class="container section-title-container"><h3 class="section-title"><span class="section-title-main" >Popular Cosplay</span></h3></div><div class="slider"><a href="/a/">A</a></div></body></html>"#;
        let mut sess = HtmlSession::default();
        let root = sess.parse(raw);
        let root_outer = sess.html(root, true);
        let h3s = sess.select(root, "h3", false).unwrap();
        assert_eq!(h3s.len(), 1);
        let h3_outer = sess.html(h3s[0], true);
        assert!(
            root_outer.contains(&h3_outer),
            "child outerHtml must match root outerHtml substring:\nchild={h3_outer}\nroot={root_outer}"
        );
    }

    #[test]
    fn test_table_row_fragment_select_and_attr() {
        let raw = r#"<!doctype html><html><body><div id="gdd"><table><tbody><tr data-k="len"><td class="gdt1">Length:</td><td class="gdt2">25 pages</td></tr></tbody></table></div></body></html>"#;
        let mut sess = HtmlSession::default();
        let root = sess.parse(raw);
        let rows = sess.select(root, "#gdd tr", false).unwrap();
        assert_eq!(rows.len(), 1);
        assert_eq!(sess.attr(rows[0], "data-k").as_deref(), Some("len"));
        let gdt1 = sess.select(rows[0], ".gdt1", true).unwrap();
        assert_eq!(gdt1.len(), 1);
        assert_eq!(sess.text(gdt1[0]), "Length:");
        let gdt2 = sess.select(rows[0], ".gdt2", true).unwrap();
        assert_eq!(gdt2.len(), 1);
        assert_eq!(sess.text(gdt2[0]), "25 pages");
    }
}
