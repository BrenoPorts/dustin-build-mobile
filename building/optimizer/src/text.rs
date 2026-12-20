use quick_xml::events::{BytesStart, Event};
use quick_xml::{Reader, Writer};

fn strip_bom(data: &[u8]) -> &[u8] {
    data.strip_prefix(b"\xEF\xBB\xBF").unwrap_or(data)
}

pub fn optimize_json(data: &[u8]) -> Option<Vec<u8>> {
    let value: serde_json::Value = serde_json::from_slice(strip_bom(data)).ok()?;
    let minified = serde_json::to_vec(&value).ok()?;
    let check: serde_json::Value = serde_json::from_slice(&minified).ok()?;
    if check != value {
        return None;
    }
    Some(minified)
}

fn normalized_start(start: &BytesStart) -> Option<BytesStart<'static>> {
    let name = start.name().0.to_string();
    let mut element = BytesStart::new(name);
    for attribute in start.attributes() {
        let attribute = attribute.ok()?;
        element.push_attribute(quick_xml::events::attributes::Attribute {
            key: attribute.key,
            value: attribute.value.into_owned().into(),
        });
    }
    Some(element.into_owned())
}

fn parses(data: &[u8]) -> bool {
    let mut reader = Reader::from_reader(data);
    let mut depth: i64 = 0;
    let mut buffer = Vec::new();
    loop {
        match reader.read_event_into(&mut buffer) {
            Ok(Event::Eof) => return depth == 0,
            Ok(Event::Start(_)) => depth += 1,
            Ok(Event::End(_)) => {
                depth -= 1;
                if depth < 0 {
                    return false;
                }
            }
            Ok(_) => {}
            Err(_) => return false,
        }
        buffer.clear();
    }
}

pub fn optimize_xml(data: &[u8]) -> Option<Vec<u8>> {
    let data = strip_bom(data);
    if !parses(data) {
        return None;
    }
    let mut reader = Reader::from_reader(data);
    let mut writer = Writer::new(Vec::with_capacity(data.len()));
    let mut buffer = Vec::new();
    loop {
        let event = reader.read_event_into(&mut buffer).ok()?;
        match event {
            Event::Eof => break,
            Event::Comment(_) => {}
            Event::Text(text) => {
                if text.contains('\n') && text.chars().all(char::is_whitespace) {
                    buffer.clear();
                    continue;
                }
                writer.write_event(Event::Text(text)).ok()?;
            }
            Event::Start(start) => writer.write_event(Event::Start(normalized_start(&start)?)).ok()?,
            Event::Empty(start) => writer.write_event(Event::Empty(normalized_start(&start)?)).ok()?,
            other => writer.write_event(other).ok()?,
        }
        buffer.clear();
    }
    let result = writer.into_inner();
    if !parses(&result) {
        return None;
    }
    Some(result)
}

pub fn optimize_shader(data: &[u8]) -> Option<Vec<u8>> {
    let text = std::str::from_utf8(strip_bom(data)).ok()?;
    let chars: Vec<char> = text.chars().collect();
    let mut stripped = String::with_capacity(text.len());
    let mut i = 0;
    while i < chars.len() {
        let c = chars[i];
        if c == '/' && chars.get(i + 1) == Some(&'/') {
            while i < chars.len() && chars[i] != '\n' {
                i += 1;
            }
            continue;
        }
        if c == '/' && chars.get(i + 1) == Some(&'*') {
            i += 2;
            let mut newlines = 0;
            while i < chars.len() && !(chars[i] == '*' && chars.get(i + 1) == Some(&'/')) {
                if chars[i] == '\n' {
                    newlines += 1;
                }
                i += 1;
            }
            i += 2;
            stripped.push(' ');
            for _ in 0..newlines {
                stripped.push('\n');
            }
            continue;
        }
        if c == '"' {
            stripped.push(c);
            i += 1;
            while i < chars.len() {
                let d = chars[i];
                stripped.push(d);
                i += 1;
                if d == '\\' && i < chars.len() {
                    stripped.push(chars[i]);
                    i += 1;
                } else if d == '"' {
                    break;
                }
            }
            continue;
        }
        stripped.push(c);
        i += 1;
    }

    let mut output = String::with_capacity(stripped.len());
    let mut pending_continuation = false;
    for line in stripped.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() && !pending_continuation {
            continue;
        }
        let mut collapsed = String::with_capacity(trimmed.len());
        let mut in_string = false;
        let mut last_space = false;
        for ch in trimmed.chars() {
            if ch == '"' {
                in_string = !in_string;
            }
            if !in_string && ch.is_whitespace() {
                if !last_space {
                    collapsed.push(' ');
                }
                last_space = true;
            } else {
                collapsed.push(ch);
                last_space = false;
            }
        }
        pending_continuation = collapsed.ends_with('\\');
        output.push_str(&collapsed);
        output.push('\n');
    }
    Some(output.into_bytes())
}
