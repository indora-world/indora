// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Cleaning of text other people will see (display names, chat).
//!
//! Removes control characters, bidirectional overrides and invisible characters
//! (used to spoof names or hide text), folds whitespace and limits the length
//! in characters. The game shows the result as plain text only.

/// Characters that are never kept: Unicode bidi controls, zero-width and
/// other invisible formatting characters.
fn invisible(c: char) -> bool {
    matches!(c,
        '\u{00AD}' | '\u{034F}' | '\u{061C}' | '\u{115F}' | '\u{1160}' | '\u{17B4}' | '\u{17B5}'
        | '\u{180B}'..='\u{180F}' | '\u{200B}'..='\u{200F}' | '\u{202A}'..='\u{202E}'
        | '\u{2060}'..='\u{206F}' | '\u{3164}' | '\u{FE00}'..='\u{FE0F}' | '\u{FEFF}'
        | '\u{FFA0}' | '\u{FFF0}'..='\u{FFFB}' | '\u{E0000}'..='\u{E007F}')
}

/// Collapses runs of whitespace to one space, drops control and invisible
/// characters, trims, and cuts to `max_chars`.
pub fn clean(input: &str, max_chars: usize) -> String {
    let mut out = String::with_capacity(input.len().min(max_chars * 4));
    let mut space = false;
    let mut n = 0;
    for c in input.chars() {
        if c.is_whitespace() {
            space = !out.is_empty();
            continue;
        }
        if c.is_control() || invisible(c) {
            continue;
        }
        if space {
            if n + 1 >= max_chars {
                break;
            }
            out.push(' ');
            n += 1;
            space = false;
        }
        if n >= max_chars {
            break;
        }
        out.push(c);
        n += 1;
    }
    out
}

/// A display name: 3..=24 characters after cleaning, letters, digits, spaces
/// and `-_.'`, at least two letters or digits.
pub fn display_name(input: &str) -> Option<String> {
    let name = clean(input, 24);
    let n = name.chars().count();
    let ok_chars = name.chars().all(|c| c.is_alphanumeric() || matches!(c, ' ' | '-' | '_' | '.' | '\''));
    let alnum = name.chars().filter(|c| c.is_alphanumeric()).count();
    (n >= 3 && ok_chars && alnum >= 2).then_some(name)
}

/// A chat line: 1..=200 characters after cleaning.
pub fn chat(input: &str) -> Option<String> {
    let text = clean(input, 200);
    (!text.is_empty()).then_some(text)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn strips_controls_and_bidi() {
        assert_eq!(clean("a\u{202E}b\u{200B}c\n\td", 50), "abc d");
        assert_eq!(clean("  lots   of   space  ", 50), "lots of space");
        assert_eq!(clean("\u{0007}bell", 50), "bell");
    }

    #[test]
    fn length_is_in_characters() {
        assert_eq!(clean("ääääää", 3), "äää");
        assert_eq!(clean("ab cd", 3), "ab");
    }

    #[test]
    fn names() {
        assert_eq!(display_name("  Flo  Rider "), Some("Flo Rider".into()));
        assert_eq!(display_name("Jürgen-2"), Some("Jürgen-2".into()));
        assert_eq!(display_name("ab"), None);
        assert_eq!(display_name("<script>"), None);
        assert_eq!(display_name("..."), None);
        assert_eq!(display_name("\u{202E}abc"), Some("abc".into()));
    }

    #[test]
    fn chat_lines() {
        assert_eq!(chat("  hi all  "), Some("hi all".into()));
        assert_eq!(chat("\u{200B}\n"), None);
        assert_eq!(chat(&"x".repeat(500)).unwrap().len(), 200);
    }
}
