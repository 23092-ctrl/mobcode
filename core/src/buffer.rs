//! Rope-based text buffer with undo/redo.
//!
//! Positions are expressed in Unicode scalar values (chars), which is what
//! the rope indexes natively. Consecutive single-char insertions are merged
//! into one undo step so that undo removes a typed word, not one letter.

use ropey::Rope;

use crate::{CoreError, Result};

#[derive(Debug, Clone, PartialEq, Eq)]
struct Edit {
    pos: usize,
    removed: String,
    inserted: String,
}

impl Edit {
    fn inverse(&self) -> Edit {
        Edit {
            pos: self.pos,
            removed: self.inserted.clone(),
            inserted: self.removed.clone(),
        }
    }
}

#[derive(Debug, Default)]
pub struct TextBuffer {
    rope: Rope,
    undo: Vec<Edit>,
    redo: Vec<Edit>,
    /// Version counter, bumped on every change (lets the UI skip redundant syncs).
    version: u64,
    /// Whether the next single-char insert may merge into the last undo step.
    can_merge: bool,
}

impl TextBuffer {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn from_text(text: &str) -> Self {
        Self {
            rope: Rope::from_str(text),
            ..Self::default()
        }
    }

    pub fn len_chars(&self) -> usize {
        self.rope.len_chars()
    }

    pub fn len_lines(&self) -> usize {
        self.rope.len_lines()
    }

    pub fn version(&self) -> u64 {
        self.version
    }

    pub fn text(&self) -> String {
        self.rope.to_string()
    }

    /// Text of a single line (without its trailing newline).
    pub fn line(&self, line: usize) -> Result<String> {
        if line >= self.rope.len_lines() {
            return Err(CoreError::Invalid(format!("line {line} out of range")));
        }
        let s = self.rope.line(line).to_string();
        Ok(s.trim_end_matches(['\n', '\r']).to_string())
    }

    /// Lines `[start, end)` — what the UI needs to paint the visible viewport.
    pub fn lines(&self, start: usize, end: usize) -> Vec<String> {
        let end = end.min(self.rope.len_lines());
        (start.min(end)..end)
            .map(|l| self.line(l).unwrap_or_default())
            .collect()
    }

    pub fn line_col_to_char(&self, line: usize, col: usize) -> Result<usize> {
        if line >= self.rope.len_lines() {
            return Err(CoreError::Invalid(format!("line {line} out of range")));
        }
        let start = self.rope.line_to_char(line);
        let line_len = self.line(line)?.chars().count();
        Ok(start + col.min(line_len))
    }

    pub fn char_to_line_col(&self, pos: usize) -> Result<(usize, usize)> {
        if pos > self.rope.len_chars() {
            return Err(CoreError::Invalid(format!("position {pos} out of range")));
        }
        let line = self.rope.char_to_line(pos);
        Ok((line, pos - self.rope.line_to_char(line)))
    }

    pub fn insert(&mut self, pos: usize, text: &str) -> Result<()> {
        self.replace(pos, pos, text)
    }

    pub fn delete(&mut self, start: usize, end: usize) -> Result<()> {
        self.replace(start, end, "")
    }

    /// Replace chars `[start, end)` with `text`. The fundamental edit.
    pub fn replace(&mut self, start: usize, end: usize, text: &str) -> Result<()> {
        if start > end || end > self.rope.len_chars() {
            return Err(CoreError::Invalid(format!(
                "range {start}..{end} out of bounds (len {})",
                self.rope.len_chars()
            )));
        }
        if start == end && text.is_empty() {
            return Ok(());
        }
        let removed = self.rope.slice(start..end).to_string();
        self.apply(&Edit {
            pos: start,
            removed: removed.clone(),
            inserted: text.to_string(),
        });

        let is_typing = removed.is_empty() && text.chars().count() == 1 && !text.contains('\n');
        let merged = is_typing
            && self.can_merge
            && self.undo.last_mut().is_some_and(|last| {
                let contiguous =
                    last.removed.is_empty() && last.pos + last.inserted.chars().count() == start;
                if contiguous {
                    last.inserted.push_str(text);
                }
                contiguous
            });
        if !merged {
            self.undo.push(Edit {
                pos: start,
                removed,
                inserted: text.to_string(),
            });
        }
        self.can_merge = is_typing;
        self.redo.clear();
        Ok(())
    }

    fn apply(&mut self, edit: &Edit) {
        let removed_len = edit.removed.chars().count();
        self.rope.remove(edit.pos..edit.pos + removed_len);
        self.rope.insert(edit.pos, &edit.inserted);
        self.version += 1;
    }

    /// Undo the last step. Returns the cursor position after the undo.
    pub fn undo(&mut self) -> Option<usize> {
        let edit = self.undo.pop()?;
        let inv = edit.inverse();
        self.apply(&inv);
        self.redo.push(edit);
        self.can_merge = false;
        Some(inv.pos + inv.inserted.chars().count())
    }

    /// Redo the last undone step. Returns the cursor position after the redo.
    pub fn redo(&mut self) -> Option<usize> {
        let edit = self.redo.pop()?;
        self.apply(&edit);
        let cursor = edit.pos + edit.inserted.chars().count();
        self.undo.push(edit);
        self.can_merge = false;
        Some(cursor)
    }

    pub fn can_undo(&self) -> bool {
        !self.undo.is_empty()
    }

    pub fn can_redo(&self) -> bool {
        !self.redo.is_empty()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn insert_delete_and_line_access() {
        let mut b = TextBuffer::from_text("hello\nworld\n");
        assert_eq!(b.len_lines(), 3);
        b.insert(5, ", there").unwrap();
        assert_eq!(b.line(0).unwrap(), "hello, there");
        let start = b.line_col_to_char(1, 0).unwrap();
        b.delete(start, start + 5).unwrap();
        assert_eq!(b.text(), "hello, there\n\n");
    }

    #[test]
    fn typing_merges_into_one_undo_step() {
        let mut b = TextBuffer::new();
        for (i, c) in "abc".chars().enumerate() {
            b.insert(i, &c.to_string()).unwrap();
        }
        assert_eq!(b.undo(), Some(0));
        assert_eq!(b.text(), "");
        assert!(!b.can_undo());
    }

    #[test]
    fn newline_breaks_merging() {
        let mut b = TextBuffer::new();
        b.insert(0, "a").unwrap();
        b.insert(1, "\n").unwrap();
        b.insert(2, "b").unwrap();
        b.undo();
        assert_eq!(b.text(), "a\n");
        b.undo();
        assert_eq!(b.text(), "a");
    }

    #[test]
    fn undo_redo_roundtrip_with_replace() {
        let mut b = TextBuffer::from_text("let x = 1;");
        b.replace(4, 5, "value").unwrap();
        assert_eq!(b.text(), "let value = 1;");
        b.undo();
        assert_eq!(b.text(), "let x = 1;");
        assert_eq!(b.redo(), Some(9));
        assert_eq!(b.text(), "let value = 1;");
    }

    #[test]
    fn new_edit_clears_redo() {
        let mut b = TextBuffer::from_text("ab");
        b.delete(0, 1).unwrap();
        b.undo();
        b.insert(0, "z").unwrap();
        assert!(!b.can_redo());
    }

    #[test]
    fn out_of_range_is_an_error_not_a_panic() {
        let mut b = TextBuffer::from_text("abc");
        assert!(b.replace(2, 10, "x").is_err());
        assert!(b.line(5).is_err());
        assert!(b.char_to_line_col(99).is_err());
    }

    #[test]
    fn unicode_positions_are_chars() {
        let mut b = TextBuffer::from_text("é😀x");
        b.delete(1, 2).unwrap();
        assert_eq!(b.text(), "éx");
        assert_eq!(b.char_to_line_col(2).unwrap(), (0, 2));
    }

    #[test]
    fn large_buffer_edits_stay_correct() {
        let text = "fn main() {}\n".repeat(200_000);
        let mut b = TextBuffer::from_text(&text);
        let pos = b.line_col_to_char(100_000, 3).unwrap();
        b.insert(pos, "_renamed").unwrap();
        assert_eq!(b.line(100_000).unwrap(), "fn _renamedmain() {}");
        assert_eq!(b.len_lines(), 200_001);
    }
}
