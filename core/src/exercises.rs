//! The exercise list and "did you mean" suggestions.
use crate::value::quote;
use serde_json::{Map, Value};
use std::collections::{BTreeMap, HashMap};
use std::sync::OnceLock;

fn catalog() -> &'static Map<String, Value> {
    static CATALOG: OnceLock<Map<String, Value>> = OnceLock::new();
    CATALOG.get_or_init(|| {
        serde_json::from_str(include_str!("../../src/paicer/data/exercises.json")).unwrap()
    })
}

/// Finding the closest id is slow, so one plan gets help with this many
/// different names. Beyond that the ids come from somewhere else entirely.
const MAX_HINTS: usize = 200;

/// Checks the exercise names of one plan and remembers its suggestions.
#[derive(Default)]
pub struct Names(HashMap<String, Option<&'static str>>);

impl Names {
    /// None for a known id, otherwise a message with a suggestion.
    pub fn unknown(&mut self, id: &str) -> Option<String> {
        if catalog().contains_key(id) {
            return None;
        }
        let hint = match self.0.get(id) {
            Some(hint) => *hint,
            None if self.0.len() < MAX_HINTS => {
                let hint = closest(&id.to_lowercase(), catalog().keys());
                self.0.insert(id.to_string(), hint);
                hint
            }
            None => None,
        };
        let hint = hint.map_or(String::new(), |found| format!(" — did you mean {}", quote(found)));
        Some(format!("Unknown exercise {}{hint}. Run paicer exercises --search.", quote(id)))
    }
}

/// An id that `Names` accepted.
pub fn name(id: &str) -> &'static str {
    catalog()[id]["name"].as_str().unwrap()
}

fn key(text: &str) -> String {
    text.to_lowercase().replace(' ', "_")
}

fn category(entry: &'static Value) -> &'static str {
    entry["category"].as_str().unwrap()
}

/// Ids whose id or category contains the term, in catalog order.
pub fn search(term: &str) -> Vec<String> {
    let needle = key(term);
    let hit = |(id, entry): &(&String, &'static Value)| {
        id.contains(&needle) || category(entry).contains(&needle)
    };
    catalog().iter().filter(hit).map(|(id, _)| id.clone()).collect()
}

/// Every category with its number of exercises, sorted by name.
pub fn categories() -> Vec<(String, usize)> {
    let mut counts = BTreeMap::new();
    for entry in catalog().values() {
        *counts.entry(category(entry).to_string()).or_insert(0) += 1;
    }
    counts.into_iter().collect()
}

pub fn in_category(name: &str) -> Vec<String> {
    let name = key(name);
    let rows = catalog().iter().filter(|(_, entry)| category(entry) == name);
    rows.map(|(id, _)| id.clone()).collect()
}

/// The closest of the options, for "did you mean" messages.
pub fn suggest(value: &str, options: &[String]) -> Option<String> {
    closest(value, options.iter()).map(str::to_string)
}

/// The same choice as Python's difflib.get_close_matches(word, options, 1, 0.6).
fn closest<'a>(word: &str, options: impl Iterator<Item = &'a String>) -> Option<&'a str> {
    let word: Vec<char> = word.chars().collect();
    let mut places: HashMap<char, Vec<usize>> = HashMap::new();
    word.iter().enumerate().for_each(|(i, c)| places.entry(*c).or_default().push(i));
    let counts: HashMap<char, usize> = places.iter().map(|(c, at)| (*c, at.len())).collect();
    if word.len() >= 200 {
        // difflib ignores very common characters in long text.
        let limit = word.len() / 100 + 1;
        places.retain(|_, at| at.len() <= limit);
    }
    let mut best: Option<(f64, &str)> = None;
    for id in options {
        let other: Vec<char> = id.chars().collect();
        // Python calls two empty texts equal.
        let total = (word.len() + other.len()) as f64;
        if total == 0.0 {
            return Some(id);
        }
        // Two quick upper limits, by length and then by shared characters.
        let least = best.map_or(0.6, |b| b.0);
        if 2.0 * word.len().min(other.len()) as f64 / total < least
            || 2.0 * shared(&other, &counts) as f64 / total < least
        {
            continue;
        }
        let score = 2.0 * same(&other, &word, &places) as f64 / total;
        if score >= 0.6 && best.is_none_or(|b| (score, id.as_str()) > b) {
            best = Some((score, id));
        }
    }
    best.map(|b| b.1)
}

/// How many characters two texts share, in any order.
fn shared(other: &[char], counts: &HashMap<char, usize>) -> usize {
    let mut used: HashMap<char, usize> = HashMap::new();
    let fits = |c: &&char| {
        let used = used.entry(**c).or_default();
        *used += 1;
        counts.get(*c).is_some_and(|count| *used <= *count)
    };
    other.iter().filter(fits).count()
}

type Span = (usize, usize);

/// How many characters two texts share, longest common runs first.
/// A list of what is left to compare, not recursion: long texts would need
/// more stack than a thread has.
fn same(a: &[char], b: &[char], places: &HashMap<char, Vec<usize>>) -> usize {
    let mut total = 0;
    let mut left = vec![((0, a.len()), (0, b.len()))];
    while let Some((x, y)) = left.pop() {
        let (i, j, size) = longest(a, b, places, x, y);
        if size > 0 {
            total += size;
            left.push(((x.0, i), (y.0, j)));
            left.push(((i + size, x.1), (j + size, y.1)));
        }
    }
    total
}

/// The longest run two parts share: where it starts in each, and its length.
fn longest(
    a: &[char],
    b: &[char],
    places: &HashMap<char, Vec<usize>>,
    x: Span,
    y: Span,
) -> (usize, usize, usize) {
    let (mut i0, mut j0, mut size) = (x.0, y.0, 0);
    let mut lengths: HashMap<usize, usize> = HashMap::new();
    for (i, c) in a.iter().enumerate().take(x.1).skip(x.0) {
        let mut next = HashMap::new();
        for &j in places.get(c).map_or(&[][..], |v| v) {
            if j < y.0 {
                continue;
            }
            if j >= y.1 {
                break;
            }
            let run = 1 + if j > 0 { lengths.get(&(j - 1)).copied().unwrap_or(0) } else { 0 };
            next.insert(j, run);
            if run > size {
                (i0, j0, size) = (i + 1 - run, j + 1 - run, run);
            }
        }
        lengths = next;
    }
    while i0 > x.0 && j0 > y.0 && a[i0 - 1] == b[j0 - 1] {
        (i0, j0, size) = (i0 - 1, j0 - 1, size + 1);
    }
    while i0 + size < x.1 && j0 + size < y.1 && a[i0 + size] == b[j0 + size] {
        size += 1;
    }
    (i0, j0, size)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn search_matches_ids_and_categories() {
        let found = search("Bench Press");
        assert_eq!(found.len(), 28);
        assert_eq!(found[0], "alternating_dumbbell_chest_press");
        assert_eq!(found[27], "wide_grip_barbell_bench_press");
        assert!(search("nothing like this").is_empty());
    }

    #[test]
    fn categories_are_sorted_and_counted() {
        let all = categories();
        assert_eq!(all.len(), 51);
        assert_eq!(all[0], ("banded".to_string(), 60));
        assert_eq!(all[50], ("warm_up".to_string(), 91));
        assert_eq!(all.iter().map(|(_, count)| count).sum::<usize>(), 1846);
        let squats = in_category("Squat");
        assert_eq!((squats.len(), squats[0].as_str()), (101, "air_squat"));
        assert!(in_category("nope").is_empty());
    }

    #[test]
    fn long_texts_fit_a_small_stack() {
        // Swapping neighbours leaves thousands of short runs in common.
        let letters: Vec<char> = (0..6_000).filter_map(|n| char::from_u32(0x4e00 + n)).collect();
        let value: String = letters.iter().collect();
        let option: String = letters.chunks(2).flat_map(|pair| [pair[1], pair[0]]).collect();
        let work = move || suggest(&value, &[option]);
        let thread = std::thread::Builder::new().stack_size(256 * 1024).spawn(work).unwrap();
        assert_eq!(thread.join().unwrap(), None);
    }

    #[test]
    fn suggestions_match_pythons() {
        let ids: Vec<String> = catalog().keys().cloned().collect();
        let names: Vec<String> = categories().into_iter().map(|(name, _)| name).collect();
        for (value, options, want) in [
            ("air_squats", &ids, Some("air_squat")),
            ("barbell squat", &ids, Some("barbell_box_squat")),
            ("sqat", &names, Some("squat")),
            ("benchpress", &names, Some("bench_press")),
            ("zzzz", &ids, None),
            ("", &ids, None),
            (&"bench".repeat(60), &ids, None),
        ] {
            assert_eq!(suggest(value, options).as_deref(), want, "{value}");
        }
    }
}
