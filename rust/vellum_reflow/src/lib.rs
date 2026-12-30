use std::ffi::{CStr, CString};
use std::os::raw::c_char;

#[derive(Debug, Clone)]
pub struct TextBlock {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
    pub text: String,
}

/// Strips running headers/footers (top/bottom 7% of normalized page) and stitches
/// 2-column PDF blocks into flowing paragraphs.
pub fn reflow_blocks(blocks: &[TextBlock]) -> Vec<String> {
    // 1. Filter out running headers/footers & empty blocks
    let mut body: Vec<TextBlock> = blocks
        .iter()
        .filter(|b| {
            let t = b.text.trim();
            if t.is_empty() {
                return false;
            }
            let in_header = b.y < 0.06 && t.len() < 80;
            let in_footer = b.y > 0.93 && t.len() < 80;
            !(in_header || in_footer)
        })
        .cloned()
        .collect();

    if body.is_empty() {
        return Vec::new();
    }

    // 2. Detect 2-column layout: narrow blocks clustered on left (<0.48) and right (>=0.48)
    let left_count = body
        .iter()
        .filter(|b| b.width < 0.48 && (b.x + b.width * 0.5) < 0.48)
        .count();
    let right_count = body
        .iter()
        .filter(|b| b.width < 0.48 && (b.x + b.width * 0.5) >= 0.50)
        .count();

    let is_two_column = left_count >= 2 && right_count >= 2;

    if is_two_column {
        let mut left: Vec<TextBlock> = Vec::new();
        let mut right: Vec<TextBlock> = Vec::new();
        let mut spanning: Vec<TextBlock> = Vec::new();

        for b in body.drain(..) {
            if b.width >= 0.55 {
                spanning.push(b);
            } else if (b.x + b.width * 0.5) < 0.49 {
                left.push(b);
            } else {
                right.push(b);
            }
        }

        spanning.sort_by(|a, b| a.y.partial_cmp(&b.y).unwrap());
        left.sort_by(|a, b| a.y.partial_cmp(&b.y).unwrap());
        right.sort_by(|a, b| a.y.partial_cmp(&b.y).unwrap());

        body.extend(spanning);
        body.extend(left);
        body.extend(right);
    } else {
        body.sort_by(|a, b| {
            let dy = (a.y - b.y).abs();
            if dy < 0.012 {
                a.x.partial_cmp(&b.x).unwrap()
            } else {
                a.y.partial_cmp(&b.y).unwrap()
            }
        });
    }

    // 3. Stitch wrapped lines & hyphenations into paragraphs
    let mut paragraphs: Vec<String> = Vec::new();
    let mut current = String::new();
    let mut prev_y: Option<f64> = None;
    let mut prev_h: f64 = 0.02;

    for b in body {
        let line = b.text.trim();
        let new_para = match prev_y {
            Some(py) => (b.y - py) > (prev_h * 1.9).max(0.032),
            None => false,
        };

        if new_para && !current.is_empty() {
            paragraphs.push(current.trim().to_string());
            current.clear();
        }

        if current.ends_with('-') && !current.ends_with("--") {
            current.pop();
            current.push_str(line);
        } else {
            if !current.is_empty() {
                current.push(' ');
            }
            current.push_str(line);
        }

        prev_y = Some(b.y);
        prev_h = b.height.max(0.015);
    }

    if !current.trim().is_empty() {
        paragraphs.push(current.trim().to_string());
    }

    paragraphs
}

/// FFI entry point: accepts tab-delimited lines `x\ty\tw\th\ttext\n` and returns
/// reflowed paragraphs separated by `\n\n`. Caller must free with `vellum_free_string`.
#[no_mangle]
pub unsafe extern "C" fn vellum_reflow_page(input: *const c_char) -> *mut c_char {
    if input.is_null() {
        return std::ptr::null_mut();
    }
    let c_str = unsafe { CStr::from_ptr(input) };
    let Ok(raw) = c_str.to_str() else {
        return std::ptr::null_mut();
    };

    let mut blocks = Vec::new();
    for line in raw.lines() {
        let parts: Vec<&str> = line.splitn(5, '\t').collect();
        if parts.len() == 5 {
            if let (Ok(x), Ok(y), Ok(w), Ok(h)) = (
                parts[0].parse::<f64>(),
                parts[1].parse::<f64>(),
                parts[2].parse::<f64>(),
                parts[3].parse::<f64>(),
            ) {
                blocks.push(TextBlock {
                    x,
                    y,
                    width: w,
                    height: h,
                    text: parts[4].to_string(),
                });
            }
        }
    }

    let paragraphs = reflow_blocks(&blocks);
    let joined = paragraphs.join("\n\n");
    CString::new(joined)
        .map(CString::into_raw)
        .unwrap_or(std::ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn vellum_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        drop(unsafe { CString::from_raw(ptr) });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn strips_headers_footers_and_stitches_two_columns() {
        let blocks = vec![
            TextBlock { x: 0.1, y: 0.02, width: 0.8, height: 0.02, text: "JOURNAL OF OPTICS".into() },
            TextBlock { x: 0.08, y: 0.15, width: 0.38, height: 0.02, text: "Left column starts with hy-".into() },
            TextBlock { x: 0.08, y: 0.175, width: 0.38, height: 0.02, text: "phenated words.".into() },
            TextBlock { x: 0.54, y: 0.15, width: 0.38, height: 0.02, text: "Right column follows".into() },
            TextBlock { x: 0.54, y: 0.175, width: 0.38, height: 0.02, text: "after left column.".into() },
            TextBlock { x: 0.48, y: 0.96, width: 0.05, height: 0.02, text: "42".into() },
        ];
        let out = reflow_blocks(&blocks);
        assert_eq!(out.len(), 1);
        assert_eq!(
            out[0],
            "Left column starts with hyphenated words. Right column follows after left column."
        );
    }
}
