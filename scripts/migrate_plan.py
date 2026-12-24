#!/usr/bin/env python3
"""Convert a plan from Paicer 0.3 or earlier to the 0.4 format.

    uv run python scripts/migrate_plan.py my-plan.yaml --units imperial

Writes my-plan.v1.yaml next to the original and never changes the original.
Only the workout structure is rewritten. Comments, wording and layout
elsewhere stay as they are, and shared YAML sessions stay shared.

Check the result with `paicer validate` and `paicer sync all --dry-run`.
Then `paicer plan apply my-plan.v1.yaml --plan my-plan.yaml` previews
replacing the original and keeps a backup.
"""

import argparse
import json
import re
import sys
import unicodedata
from pathlib import Path

try:
    import yaml

    from paicer import _core
    from paicer.config import read_config
    from paicer.integrations.garmin_exercises import paicer_exercise
    from paicer.validation import check_text
except ImportError:
    # This copy belongs to a checkout. An installed Paicer lacks what it needs.
    sys.exit(
        "Convert the plan with this command instead:\n"
        "uv run --no-project --with paicer==0.4.1 "
        "https://raw.githubusercontent.com/cvitan-dev/paicer/0.4.1/scripts/migrate_plan.py "
        "my-plan.yaml"
    )

STEP_TYPES = {
    1: "warmup",
    2: "cooldown",
    3: "work",
    4: "recovery",
    5: "rest",
    6: "repeat",
}
CONDITIONS = {1: "lap.button", 2: "time", 3: "distance", 10: "reps"}
TARGETS = {
    1: "no.target",
    2: "power.zone",
    3: "cadence",
    4: "heart.rate.zone",
    5: "speed.zone",
    6: "pace.zone",
}
FIELDS = {"strength": "exercises", "multisport": "legs"}
# Comments that only repeat a value in other units, such as "# 5 mi" or
# "# 5:10/km in m/s (faster)". Anything more is the athlete's own note.
UNIT_NOTE = re.compile(
    r"#\s*~?[\d:.,–-]+\s*/?(?:km|mi|miles?|m|yds?|min|sec|s|lb|kg)"
    r"(?:\s+in\s+m/s)?(?:\s+\((?:faster|slower)\))?"
)
CUE = re.compile(r"(\d+) reps?(?: @ RPE (\d+(?:\.\d+)?)(?:[-–](\d+(?:\.\d+)?))?)?")


MILE = _core.convert(1, "mi", "m")

# Text safe to write without quotes. A note such as "Yes" is not.
PLAIN = {
    *STEP_TYPES.values(),
    *("m", "km", "mi", "yd", "s", "min", "h", "kg", "lb"),
    *("hr_zone", "pace", "power", "speed", "cadence"),
    *("sec_per_km", "sec_per_mi", "W", "m_per_s", "rpm"),
    *("run", "bike", "swim", "track"),
    *_core.search(""),  # every exercise id
}


class MigrationError(ValueError):
    pass


def comment_in(line):
    """Return the comment on a line of YAML, ignoring # inside quotes."""
    blank = re.sub(r"\"(?:\\.|[^\"])*\"|'[^']*'", lambda m: "_" * len(m[0]), line)
    found = re.search(r"(?:^|\s)(#.*)", blank)
    return found and line[found.start(1) :].strip()


def fail(node, message):
    raise MigrationError(f"Line {node.start_mark.line + 1}: {message}")


def pairs(node):
    return {key.value: (key, value) for key, value in node.value}


def measure(value, unit):
    value = round(value, 3)
    return {"value": int(value) if value == int(value) else value, "unit": unit}


def duration(seconds):
    if seconds >= 60 and seconds % 60 == 0:
        return measure(seconds / 60, "min")
    return measure(seconds, "s")


def distance(meters, units):
    """Recover the distance the athlete meant, such as 1609 -> 1 mi."""
    if units == "imperial" and meters % 500:
        for grid in (1, 0.25, 0.1):
            miles = round(meters / MILE / grid) * grid
            if miles and abs(miles * MILE - meters) <= 2:
                return measure(miles, "mi")
    return measure(meters / 1000, "km") if meters >= 1000 else measure(meters, "m")


def pace(first, second, units):
    """Old plans held seconds per km or metres per second in one field.

    No runner covers a kilometre in 20 seconds or runs at 20 m/s, so the
    size of the number tells them apart.
    """
    per_km = [1000 / v if v < 20 else v for v in (first, second)]
    factor = MILE / 1000 if units == "imperial" else 1
    values = []
    for value in sorted(v * factor for v in per_km):
        nearest = round(value / 5) * 5
        values.append(nearest if abs(nearest - value) <= 1 else round(value))
    unit = "sec_per_mi" if units == "imperial" else "sec_per_km"
    return {"type": "pace", "min": values[0], "max": values[1], "unit": unit}


class Converter:
    """Turn old step nodes into plain data in the new format."""

    def __init__(self, units, load_unit):
        self.units = units
        self.load_unit = load_unit
        self.construct = yaml.SafeLoader("").construct_object

    def value(self, node):
        return self.construct(node, deep=True)

    def choice(self, node, step, key, id_key, options):
        value = step.get(key)
        if isinstance(value, dict):
            value = value.get(id_key)
        value = options.get(value, value)
        if value == "interval":
            value = "work"
        if value not in options.values():
            fail(node, f"{key} {value!r} has no equivalent in the new format.")
        return value

    def content(self, node, sport):
        """Convert a `garmin` mapping."""
        fields = pairs(node)
        if sport == "multisport":
            return [
                {
                    "sport": self.value(pairs(leg)["sport"][1]),
                    "steps": self.steps(
                        pairs(leg)["steps"][1], self.value(pairs(leg)["sport"][1])
                    ),
                }
                for leg in fields["legs"][1].value
            ]
        if sport == "strength":
            return self.blocks(fields["steps"][1])
        return self.steps(fields["steps"][1], sport)

    def steps(self, sequence, sport):
        return [self.step(node, sport) for node in sequence.value]

    def step(self, node, sport):
        old = self.value(node)
        kind = self.choice(node, old, "stepType", "stepTypeId", STEP_TYPES)
        if kind == "repeat":
            return {
                "repeat": old["numberOfIterations"],
                "steps": self.steps(pairs(node)["steps"][1], sport),
            }
        new = {"type": kind, **self.ending(node, old)}
        if "reps" in new:
            fail(node, "reps outside a strength workout has no equivalent.")
        try:
            target = self.target(node, old)
        except MigrationError:
            # 0.3 never read targets on swim steps, so they could be incomplete.
            if sport != "swim":
                raise
            target = None
        if target:
            new["target"] = target
        if old.get("description"):
            new["description"] = old["description"]
        return new

    def ending(self, node, old):
        kind = self.choice(node, old, "endCondition", "conditionTypeId", CONDITIONS)
        amount = old.get("endConditionValue")
        if kind == "lap.button":
            return {"manual": True}
        if not isinstance(amount, (int, float)):
            fail(node, "endConditionValue is missing or is not a number.")
        if kind == "time":
            return {"duration": duration(amount)}
        if kind == "distance":
            return {"distance": distance(amount, self.units)}
        return {"reps": amount}

    @staticmethod
    def needed(node, old, key):
        if not isinstance(old.get(key), (int, float)):
            fail(node, f"{key} is missing or is not a number.")
        return old[key]

    def target(self, node, old):
        if "targetType" not in old:
            return None
        kind = self.choice(node, old, "targetType", "workoutTargetTypeId", TARGETS)
        if kind == "no.target":
            return None
        if kind == "heart.rate.zone":
            return {"type": "hr_zone", "zone": self.needed(node, old, "zoneNumber")}
        first = self.needed(node, old, "targetValueOne")
        second = self.needed(node, old, "targetValueTwo")
        if kind == "pace.zone":
            return pace(first, second, self.units)
        name, unit = {
            "power.zone": ("power", "W"),
            "cadence": ("cadence", "rpm"),
            "speed.zone": ("speed", "m_per_s"),
        }[kind]
        low, high = sorted((first, second))
        return {"type": name, "min": low, "max": high, "unit": unit}

    def blocks(self, sequence):
        blocks = []
        flat = []

        def flush():
            for exercise in self.sets(flat):
                blocks.append(
                    {"exercise": exercise.pop("exercise"), "sets": 1, **exercise}
                )
            flat.clear()

        for node in sequence.value:
            old = self.value(node)
            if "numberOfIterations" not in old:
                flat.append(node)
                continue
            flush()
            exercises = self.sets(pairs(node)["steps"][1].value)
            sets = old["numberOfIterations"]
            if len(exercises) == 1:
                (exercise,) = exercises
                blocks.append(
                    {"exercise": exercise.pop("exercise"), "sets": sets, **exercise}
                )
            else:
                blocks.append({"superset": exercises, "sets": sets})
        flush()
        return blocks

    def sets(self, nodes):
        exercises = []
        for node in nodes:
            old = self.value(node)
            kind = self.choice(node, old, "stepType", "stepTypeId", STEP_TYPES)
            if kind == "repeat":
                fail(node, "a repeat inside a strength repeat has no equivalent.")
            if kind == "rest":
                rest = self.ending(node, old)
                if not exercises or "rest" in exercises[-1]:
                    fail(node, "a strength rest has to follow a set.")
                if "manual" not in rest and "duration" not in rest:
                    fail(node, "a strength rest ends on time or the lap button.")
                exercises[-1]["rest"] = rest.get("duration", rest)
            else:
                exercises.append(self.exercise(node, old))
        return exercises

    def exercise(self, node, old):
        pair = tuple(str(old.get(k)).upper() for k in ("category", "exerciseName"))
        exercise = paicer_exercise(*pair)
        if exercise is None:
            fail(node, f"unknown exercise {'/'.join(pair)}.")
        new = {"exercise": exercise, **self.ending(node, old)}
        if old.get("weightValue"):
            if self.load_unit is None:
                # 0.3 sent the bare number, which Garmin showed in the account's
                # own unit. A wrong guess would change the prescribed weight.
                fail(
                    node,
                    f"is weightValue {old['weightValue']} in lb or kg? Pass "
                    "--load-unit with the unit your Garmin account shows.",
                )
            new["load"] = measure(old["weightValue"], self.load_unit)
        text = old.get("description")
        cue = CUE.fullmatch(text or "")
        if cue and int(cue[1]) == new.get("reps"):
            # Paicer now writes this cue itself.
            effort = [json.loads(v) for v in cue.groups()[1:] if v]
            if len(effort) == 2:
                new["rpe"] = {"min": effort[0], "max": effort[1]}
            elif effort:
                new["rpe"] = effort[0]
        elif text:
            new["description"] = text
        return new


def scalar(value):
    if isinstance(value, str) and value in PLAIN:
        return value
    return json.dumps(value, ensure_ascii=False)


def dump(items, indent):
    """Write a list of mappings, with small ones such as distances inline."""
    pad = " " * indent
    lines = []
    for item in items:
        prefix = "- "
        for key, value in item.items():
            if isinstance(value, list):
                lines.append(f"{pad}{prefix}{key}:")
                lines.append(dump(value, indent + 4))
            elif isinstance(value, dict):
                inner = ", ".join(f"{k}: {scalar(v)}" for k, v in value.items())
                lines.append(f"{pad}{prefix}{key}: {{{inner}}}")
            else:
                lines.append(f"{pad}{prefix}{key}: {scalar(value)}")
            prefix = "  "
    return "\n".join(lines)


def slug(text):
    text = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode()
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")[:48].strip("-") or "x"


class Migration:
    def __init__(self, text, units, load_unit):
        self.text = text
        self.units = units
        self.edits = []
        self.notes = []
        self.ids = set()
        self.converter = Converter(units, load_unit)
        self.sports = {}
        self.converted = set()

    def replace(self, start, end, new):
        self.edits.append((start, end, new))

    def run(self):
        root = yaml.compose(self.text, Loader=yaml.SafeLoader)
        if not isinstance(root, yaml.MappingNode):
            raise MigrationError("Line 1: expected a plan mapping.")
        top = pairs(root)
        if "schema_version" in top:
            raise MigrationError("This plan already uses the new format.")
        for key in ("plan", "phases"):
            if key not in top:
                raise MigrationError(f"Line 1: missing {key}.")
        self.header(root)
        self.plan(top["plan"][1])
        for phase in top["phases"][1].value:
            for week in pairs(phase)["weeks"][1].value:
                fields = pairs(week)
                for workout in fields["workouts"][1].value:
                    self.workout(workout, self.converter.value(fields["week"][1]))
        for name, (key, value) in top.items():
            if name not in ("plan", "phases", "reviews"):
                self.replace(
                    key.start_mark.index,
                    key.end_mark.index,
                    "x-" + slug(name.removeprefix("x-")),
                )
                self.shared(value)
        for start, end, new in sorted(self.edits, reverse=True):
            self.text = self.text[:start] + new + self.text[end:]
        return self.text, self.notes

    def header(self, root):
        """Put the version below a leading comment block, if there is one."""
        lead = re.match(r"(?:#[^\n]*\n)*(?:---[^\n]*\n)?", self.text).end()
        at = min(lead, root.start_mark.index)
        self.replace(at, at, "schema_version: 1\n")

    def insert(self, mapping, lines):
        key = mapping.value[0][0]
        if mapping.flow_style:
            fail(mapping, "write this mapping in block style first.")
        pad = " " * key.start_mark.column
        self.replace(
            key.start_mark.index,
            key.start_mark.index,
            "".join(f"{line}\n{pad}" for line in lines),
        )

    def plan(self, node):
        fields = pairs(node)
        lines = [f"id: {json.dumps(slug(fields['name'][1].value))}", f"units: {self.units}"]
        if "training_days" not in fields:
            lines.append("training_days: [1, 2, 3, 4, 5, 6, 7]")
        self.insert(node, lines)

    def workout(self, node, week):
        if "<<" in pairs(node):
            fail(node, "expand the YAML merge key (<<) first.")
        if id(node) in self.converted:
            fail(node, "a whole workout is reused. Copy it so each has its own id.")
        self.converted.add(id(node))
        fields = pairs(node)
        base = candidate = f"w{week}-{slug(fields['name'][1].value)}"
        number = 1
        while candidate in self.ids:
            number += 1
            candidate = f"{base}-{number}"
        self.ids.add(candidate)
        lines = [f"id: {candidate}"]
        sport = fields["type"][1].value if "type" in fields else "run"
        if "type" not in fields:
            lines.append("type: run")
        self.insert(node, lines)
        if "garmin" in fields:
            if sport == "race":
                fail(fields["garmin"][0], "a race cannot have steps. Remove them.")
            self.garmin(*fields["garmin"], sport)
        if "skip_garmin" in fields:
            self.skip(*fields["skip_garmin"], "garmin" in fields)
        if "race_strategy" in fields:
            self.strategy(fields["race_strategy"][1])

    def garmin(self, key, value, sport):
        field = FIELDS.get(sport, "steps")
        if self.is_alias(key, value):
            self.alias(key, value, sport, field)
            return
        source = "legs" if sport == "multisport" else "steps"
        inner_key, inner = pairs(value).get(source, (None, None))
        if inner is None:
            fail(value, f"expected {source}.")
        anchor = self.anchor(value)
        if self.is_alias(inner_key, inner):
            if anchor:
                fail(value, "an anchor around another alias is not supported.")
            self.remember(inner, sport)
            name = self.anchor(inner)
            self.swap(key.start_mark.index, value, f"{field}: *{name}")
            return
        inner_anchor = self.anchor(inner)
        if anchor and inner_anchor:
            fail(value, "two anchors on one session are not supported.")
        self.remember(value, sport)
        self.remember(inner, sport)
        body = dump(
            self.converter.content(value, sport), key.start_mark.column + 2
        )
        name = anchor or inner_anchor
        head = f"{field}: &{name}" if name else f"{field}:"
        self.swap(key.start_mark.index, value, f"{head}\n{body}")

    def alias(self, key, value, sport, field):
        self.remember(value, sport)
        # The alias may follow on a later line, after comments.
        match = re.compile(r"\s*:(?:\s|#[^\n]*)*(\*[^\s,}\]]+)").match(
            self.text, key.end_mark.index
        )
        if not match:
            fail(key, "cannot read this alias. Write it as garmin: *name.")
        self.replace(key.start_mark.index, match.end(), f"{field}: {match[1]}")

    def remember(self, node, sport):
        field = FIELDS.get(sport, "steps")
        known = self.sports.setdefault(id(node), sport)
        if FIELDS.get(known, "steps") != field:
            fail(node, f"this session is shared by {known} and {sport} workouts.")

    @staticmethod
    def is_alias(key, value):
        return value.start_mark.index < key.start_mark.index

    def anchor(self, node):
        match = re.compile(r"&([^\s,\[\]{}]+)").match(self.text, node.start_mark.index)
        return match and match[1]

    def shared(self, node, seen=None):
        """Convert sessions defined in a top-level block for reuse."""
        seen = set() if seen is None else seen
        if id(node) in seen or not isinstance(node, yaml.CollectionNode):
            return
        seen.add(id(node))
        sport = self.sports.get(id(node))
        mapping = isinstance(node, yaml.MappingNode)
        fields = pairs(node) if mapping else {}
        anchor = self.anchor(node)
        for key, inner in fields.values():
            if key.value not in ("steps", "legs") or self.is_alias(key, inner):
                continue
            # The name can sit on the list inside: `steps: &name`.
            sport = sport or self.sports.get(id(inner))
            if anchor and self.anchor(inner):
                fail(node, "two anchors on one session are not supported.")
            anchor = anchor or self.anchor(inner)
        if mapping and sport is None:
            if "legs" in fields:
                sport = "multisport"
            elif "steps" in fields and "numberOfIterations" not in fields:
                sport = "strength" if "exerciseName" in self.span(node) else "run"
        if sport is None:
            for child in node.value:
                self.shared(child[1] if mapping else child, seen)
            return
        if mapping:
            content = self.converter.content(node, sport)
            column = fields[next(iter(fields))][0].start_mark.column
        else:
            content = (
                self.converter.blocks(node)
                if sport == "strength"
                else self.converter.steps(node, sport)
            )
            column = node.value[0].start_mark.column - 2
        head = f"&{anchor}\n" if anchor else "\n"
        self.swap(node.start_mark.index, node, head + dump(content, column))

    def span(self, node):
        return self.text[node.start_mark.index : self.end(node)]

    def end(self, node):
        """Block nodes end after trailing comments, which belong to what follows."""
        end = node.end_mark.index
        if node.flow_style:
            return end
        lines = self.text[:end].rstrip().split("\n")
        while lines[-1].lstrip().startswith("#") or not lines[-1].strip():
            lines.pop()
        return len("\n".join(lines))

    def swap(self, start, node, new):
        end = self.end(node)
        line = self.text.count("\n", 0, start) + 1
        for offset, text in enumerate(self.text[start:end].split("\n")):
            self.note(line + offset, text)
        self.replace(start, end, new)

    def note(self, line, text):
        comment = comment_in(text)
        if comment and not UNIT_NOTE.fullmatch(comment):
            self.notes.append(f"Line {line}: dropped comment {comment}")

    def skip(self, key, value, structured):
        off = self.converter.value(value) is True
        if off and structured:
            pad = " " * (key.start_mark.column + 2)
            self.replace(
                key.start_mark.index,
                value.end_mark.index,
                f"delivery:\n{pad}garmin: {{enabled: false}}",
            )
            return
        # Nothing to sync, so the flag has no meaning any more.
        start = self.text.rfind("\n", 0, key.start_mark.index) + 1
        if self.text[start : key.start_mark.index].strip():
            fail(key, "move skip_garmin below the first key of the workout.")
        stop = self.text.find("\n", value.end_mark.index)
        rest = self.text[value.end_mark.index : None if stop < 0 else stop]
        self.note(value.end_mark.line + 1, rest)
        self.replace(start, len(self.text) if stop < 0 else stop + 1, "")

    def strategy(self, node):
        if not isinstance(node, yaml.MappingNode):
            return
        found = pairs(node).get("cap_release_km")
        if found and node.start_mark.index not in self.converted:
            self.converted.add(node.start_mark.index)
            key, value = found
            self.replace(
                key.start_mark.index,
                value.end_mark.index,
                f"cap_release: {{value: {value.value}, unit: km}}",
            )


def migrate(text, units, load_unit=None):
    """Return (new text, notes about anything worth checking)."""
    return Migration(text, units, load_unit).run()


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("plan", type=Path)
    parser.add_argument("-o", "--output", type=Path, help="default: PLAN.v1.yaml")
    parser.add_argument(
        "--units",
        choices=["metric", "imperial"],
        default=read_config().get("units", "metric"),
        help="units to write distances and paces in (default: your Paicer setting)",
    )
    parser.add_argument(
        "--load-unit",
        choices=["kg", "lb"],
        help="unit of weightValue numbers, if the plan has any: what your Garmin account shows",
    )
    args = parser.parse_args()
    output = args.output or args.plan.with_suffix(".v1.yaml")
    try:
        old = args.plan.read_text(encoding="utf-8-sig")
        text, notes = migrate(old, args.units, args.load_unit)
        errors = check_text(text)
        if errors:
            lines = [f"{e['path']}: {e['message']}" for e in errors]
            raise MigrationError("\n".join(["Fix these in the original:", *lines]))
        with open(output, "x", encoding="utf-8") as file:
            file.write(text)
    except FileExistsError:
        sys.exit(f"{output} already exists. Choose another path with -o.")
    except (OSError, MigrationError, yaml.YAMLError) as exc:
        sys.exit(str(exc))
    for note in notes:
        print(note)
    print(f"Wrote {output}")


if __name__ == "__main__":
    main()
