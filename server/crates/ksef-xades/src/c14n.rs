//! Minimal exclusive C14N for KSeFolio-generated XAdES documents.

use quick_xml::escape::unescape;
use quick_xml::events::Event;
use quick_xml::reader::Reader;
use std::collections::BTreeMap;

pub fn canonicalize_exclusive(xml: &str) -> String {
    let input = strip_xml_declaration(xml.trim());
    let mut reader = Reader::from_str(input);
    reader.config_mut().trim_text(false);
    let mut out = String::with_capacity(input.len());
    let mut buf = Vec::new();
    let mut after_markup = true;
    loop {
        match reader.read_event_into(&mut buf) {
            Ok(Event::Eof) => break,
            Ok(Event::Start(e)) => {
                after_markup = false;
                write_element(&mut out, &e, false);
            }
            Ok(Event::Empty(e)) => {
                after_markup = true;
                write_element(&mut out, &e, true);
            }
            Ok(Event::End(e)) => {
                after_markup = true;
                let end_name = e.name();
                let name = String::from_utf8_lossy(end_name.as_ref());
                out.push_str("</");
                out.push_str(&name);
                out.push('>');
            }
            Ok(Event::Text(e)) => {
                let text = e
                    .decode()
                    .map(|d| match unescape(&d) {
                        Ok(c) => c.into_owned(),
                        Err(_) => d.into_owned(),
                    })
                    .unwrap_or_default();
                if after_markup && text.trim().is_empty() {
                    continue;
                }
                after_markup = false;
                out.push_str(&text);
            }
            Ok(Event::Decl(_) | Event::DocType(_)) => {}
            Ok(_) => {}
            Err(_) => return collapse_tag_whitespace(input),
        }
        buf.clear();
    }
    collapse_tag_whitespace(&out)
}

fn write_element(out: &mut String, e: &quick_xml::events::BytesStart, empty: bool) {
    let start_name = e.name();
    let name = String::from_utf8_lossy(start_name.as_ref());
    let mut attrs = BTreeMap::new();
    for attr in e.attributes().flatten() {
        let key = String::from_utf8_lossy(attr.key.as_ref()).into_owned();
        let value = String::from_utf8_lossy(&attr.value).into_owned();
        attrs.insert(key, value);
    }
    out.push('<');
    out.push_str(&name);
    for (key, value) in &attrs {
        out.push(' ');
        out.push_str(key);
        out.push_str("=\"");
        escape_attr(value, out);
        out.push('"');
    }
    if empty {
        out.push_str("/>");
    } else {
        out.push('>');
    }
}

fn escape_attr(value: &str, out: &mut String) {
    for ch in value.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '"' => out.push_str("&quot;"),
            '<' => out.push_str("&lt;"),
            c => out.push(c),
        }
    }
}

fn strip_xml_declaration(xml: &str) -> &str {
    xml.strip_prefix("<?xml")
        .and_then(|rest| rest.find("?>").map(|i| rest[i + 2..].trim_start()))
        .unwrap_or(xml)
}

fn collapse_tag_whitespace(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    let mut in_tag = false;
    let mut last_was_space = false;
    for ch in input.chars() {
        match ch {
            '<' => {
                in_tag = true;
                last_was_space = false;
                out.push(ch);
            }
            '>' => {
                in_tag = false;
                last_was_space = false;
                out.push(ch);
            }
            c if c.is_whitespace() && !in_tag => {
                if !last_was_space && !out.ends_with('>') {
                    out.push(' ');
                    last_was_space = true;
                }
            }
            c => {
                last_was_space = false;
                out.push(c);
            }
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sorts_attributes_lexicographically() {
        let c14n = canonicalize_exclusive(r#"<root z="3" a="1" m="2"></root>"#);
        assert_eq!(c14n, r#"<root a="1" m="2" z="3"></root>"#);
    }
}
