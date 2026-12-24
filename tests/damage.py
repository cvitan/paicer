"""Make random mistakes in a plan, like a hurried edit."""

import re

ODD = [
    "5:10", "1:02:03", "2026-01-05", "2026-02-30", "2026-01-05 10:00:00", "yes", "No",
    "on", "~", "", "null", "0", "-1", "1.0", "1.5", "1e5", "1.0e+5", "010", "08", "0x1F",
    "0b11", "1_000", ".inf", ".nan", "[]", "{}", "[1, 1]", "[1, 1.0]", "{a: 1}", "'text'",
    "'  '", '"a\\nb"', '"it\'s"', "=", "<<", "!!str 5", "!!int '5'", "!x 5", "*nope",
    "true", "3000", "7", "barbell_squat", "Bench Press", "air_squats", "a: b", "- x", "é",
    "'Easy Run'", "99999999999999999999", "+5", "0.00001", "1.", ".5", "manual",
    "sec_per_km", "text # note", "x" * 400, "|\n  hi", "? a", "@x", "%x", "`x",
]
EXTRA_KEYS = [
    "extra", "5", "on", "min", "max", "zone", "repeat", "manual", "2026-01-01",
    "garmin", "superset", "x-note",
]
MARKS = [
    ":", " ", "'", '"', "-", "#", "\t", ",", "[", "}", "&a ", "*a", "0", "\u00a0", "|", ">",
]


def damage(rng, text):
    """Make one to three random mistakes, like a hurried edit."""
    lines = text.split("\n")
    for _ in range(rng.choice([1, 1, 1, 2, 3])):
        i = rng.randrange(len(lines))
        line = lines[i]
        kind = rng.randrange(8)
        found = re.match(r"^(\s*(?:- )?[\w-]+:)( .*)?$", line)
        if kind <= 3 and found:
            lines[i] = f"{found[1]} {rng.choice(ODD)}"
        elif kind == 4:
            del lines[i]
            lines = lines or [""]
        elif kind == 5:
            lines.insert(i, line)
        elif kind == 6 and found:
            pad = re.match(r"^\s*", line)[0]
            lines.insert(i, f"{pad}{rng.choice(EXTRA_KEYS)}: {rng.choice(ODD)}")
        else:
            at = rng.randrange(len(line) + 1)
            lines[i] = line[:at] + rng.choice(MARKS) + line[at + rng.choice([0, 1]) :]
    return "\n".join(lines)
