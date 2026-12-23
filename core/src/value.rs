//! A YAML value with the types PyYAML produces, and Python's way of printing it.
use std::rc::Rc;

#[derive(Debug, PartialEq)]
pub enum V {
    Null,
    Bool(bool),
    Int(i128),
    Float(f64),
    Str(String),
    /// Kept apart from text because an unquoted date is a mistake in a plan.
    /// Holds what Python's repr() prints, which is all anyone needs.
    Date(String),
    List(Vec<Rc<V>>),
    Map(Vec<(Rc<V>, Rc<V>)>),
    /// An alias that contains itself.
    Recursive,
}

impl V {
    pub fn get(&self, key: &str) -> Option<&Rc<V>> {
        match self {
            V::Map(rows) => rows
                .iter()
                .find(|(k, _)| matches!(&**k, V::Str(s) if s == key))
                .map(|(_, v)| v),
            _ => None,
        }
    }

    pub fn list(&self) -> &[Rc<V>] {
        if let V::List(rows) = self {
            rows
        } else {
            &[]
        }
    }

    pub fn str(&self) -> &str {
        if let V::Str(text) = self {
            text
        } else {
            ""
        }
    }

    pub fn int(&self) -> i128 {
        if let V::Int(n) = self {
            *n
        } else {
            0
        }
    }

    /// A finite number. Booleans are not numbers.
    pub fn number(&self) -> Option<f64> {
        match self {
            V::Int(n) => Some(*n as f64),
            V::Float(f) if f.is_finite() => Some(*f),
            _ => None,
        }
    }

    /// Text that is the same for equal values, where 1 equals 1.0.
    pub fn identity(&self) -> String {
        match self {
            V::Str(text) => format!("s{}:{text}", text.len()),
            V::Float(f) if f.fract() == 0.0 && f.abs() < 1e38 => format!("n{};", *f as i128),
            V::Float(f) => format!("n{f:?};"),
            V::Int(n) => format!("n{n};"),
            V::List(rows) => {
                format!("[{}]", rows.iter().map(|v| v.identity()).collect::<String>())
            }
            V::Map(rows) => {
                let mut rows: Vec<String> =
                    rows.iter().map(|(k, v)| k.identity() + &v.identity()).collect();
                rows.sort();
                format!("{{{}}}", rows.concat())
            }
            other => other.repr() + ";",
        }
    }

    /// Like `identity`, but as Python compares dictionary keys, where True equals 1.
    pub fn key_identity(&self) -> String {
        match self {
            V::Bool(b) => V::Int(*b as i128).identity(),
            other => other.identity(),
        }
    }

    /// Python's str().
    pub fn text(&self) -> String {
        match self {
            V::Str(text) => text.clone(),
            _ => self.repr(),
        }
    }

    /// Python's repr().
    pub fn repr(&self) -> String {
        let join = |rows: Vec<String>| rows.join(", ");
        match self {
            V::Null => "None".into(),
            V::Bool(b) => if *b { "True" } else { "False" }.into(),
            V::Int(n) => n.to_string(),
            V::Float(f) => float(*f),
            V::Str(text) => quote(text),
            V::Date(text) => text.clone(),
            V::List(rows) => format!("[{}]", join(rows.iter().map(|v| v.repr()).collect())),
            V::Map(rows) => {
                let rows = rows.iter().map(|(k, v)| format!("{}: {}", k.repr(), v.repr()));
                format!("{{{}}}", join(rows.collect()))
            }
            V::Recursive => "...".into(),
        }
    }
}

/// Python's repr() of a float.
pub fn float(f: f64) -> String {
    if f.is_nan() {
        return "nan".into();
    }
    if f.is_infinite() {
        return if f > 0.0 { "inf" } else { "-inf" }.into();
    }
    if f != 0.0 && (f.abs() >= 1e16 || f.abs() < 1e-4) {
        let text = format!("{f:e}");
        let (digits, power) = text.split_once('e').unwrap();
        return exponent(digits, power.parse().unwrap());
    }
    format!("{f:?}")
}

/// `1.5` and `-5` as Python writes them: `1.5e-05`.
pub fn exponent(digits: &str, power: i32) -> String {
    let sign = if power < 0 { '-' } else { '+' };
    format!("{digits}e{sign}{:02}", power.abs())
}

/// Python's repr() of text.
pub fn quote(text: &str) -> String {
    let mark = if text.contains('\'') && !text.contains('"') { '"' } else { '\'' };
    let mut out = String::from(mark);
    for c in text.chars() {
        match c {
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if c == mark => {
                out.push('\\');
                out.push(c)
            }
            c if printable(c) => out.push(c),
            c if (c as u32) < 0x100 => out.push_str(&format!("\\x{:02x}", c as u32)),
            c if (c as u32) < 0x10000 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push_str(&format!("\\U{:08x}", c as u32)),
        }
    }
    out.push(mark);
    out
}

/// Python hides control, format, private and unusual space characters.
/// Characters no font has yet are not listed, so those print as they are.
fn printable(c: char) -> bool {
    !(c.is_control()
        || (c.is_whitespace() && c != ' ')
        || matches!(c, '\u{ad}' | '\u{600}'..='\u{605}' | '\u{61c}' | '\u{6dd}' | '\u{70f}'
            | '\u{180e}' | '\u{200b}'..='\u{200f}' | '\u{202a}'..='\u{202e}'
            | '\u{2060}'..='\u{206f}' | '\u{e000}'..='\u{f8ff}' | '\u{feff}'
            | '\u{fff9}'..='\u{fffb}' | '\u{e0001}'..='\u{e007f}'
            | '\u{f0000}'..='\u{10ffff}'))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn numbers_print_as_python_prints_them() {
        let cases = [
            (1.0, "1.0"),
            (0.0001, "0.0001"),
            (0.00001, "1e-05"),
            (1.5e-7, "1.5e-07"),
            (1e15, "1000000000000000.0"),
            (1e16, "1e+16"),
            (-1.25e100, "-1.25e+100"),
            (f64::NEG_INFINITY, "-inf"),
        ];
        for (value, text) in cases {
            assert_eq!(float(value), text);
        }
    }

    #[test]
    fn text_prints_as_python_prints_it() {
        assert_eq!(quote("it's"), "\"it's\"");
        assert_eq!(quote("it's \"it\""), "'it\\'s \"it\"'");
        assert_eq!(quote("a\tb\\\u{a0}\u{200d}\u{e0067}é🏃"), "'a\\tb\\\\\\xa0\\u200d\\U000e0067é🏃'");
    }

    #[test]
    fn equal_values_share_an_identity() {
        let list = |rows: Vec<V>| V::List(rows.into_iter().map(Rc::new).collect());
        assert_eq!(V::Int(1).identity(), V::Float(1.0).identity());
        assert_ne!(V::Int(1).identity(), V::Bool(true).identity());
        assert_eq!(V::Int(1).key_identity(), V::Bool(true).key_identity());
        assert_ne!(V::Str("1".into()).identity(), V::Int(1).identity());
        assert_ne!(
            list(vec![V::Int(1), V::Int(2)]).identity(),
            list(vec![V::Int(12)]).identity()
        );
    }
}
