# Architecture

How Paicer works now. Update this file whenever the structure changes. It replaces separate design files, so it holds no history.

## From plan to watch

A plan is one YAML file that the athlete owns. Everything else is made from it.

```
plan.yaml ─→ check ─┬─→ Markdown or HTML document     paicer render
                    ├─→ workouts in Garmin Connect    paicer sync
                    ├─→ one week as text or JSON      paicer plan show
                    └─→ comparison with activities    paicer review
```

1. Every command that reads a plan checks all of it first and stops at any problem, before it writes a file or contacts Garmin. A problem has a `code`, a `path` such as `$.phases[0].weeks[1]` and a `message` that says how to fix it.
2. Dates are never stored. A workout names a week and a training slot. Week 1 starts on the first Monday on or after the plan's start date, and `training_days` turns the slot into a weekday.
3. `render` writes a document next to the plan. `sync` builds every selected workout before the first upload, then uploads, schedules and only then removes the workout it replaces. Garmin workouts are named `W7: Easy Run`, and that name is how sync and review find them again.

The Claude Code and Codex plugin contains no logic. Its two skills tell the assistant how to interview the athlete, write a plan and use the same commands. Plan changes go through `paicer plan apply`, which shows a preview and writes only what was previewed.

## Parts

| Part | Responsibility |
|---|---|
| `src/paicer/cli.py`, `config.py` | Commands and the settings in `~/.paicer/config` |
| `core/` | Every plan rule, in Rust. See [The Rust core](#the-rust-core) |
| `bindings/python/` | Makes the core importable as `paicer._core` |
| `bindings/swift/` | Makes the core usable from Swift, for the iPhone app |
| `ios/` | The iPhone app. See [The iPhone app](#the-iphone-app) |
| `src/paicer/validation.py` | Reads a plan file and hands its text to the core |
| `src/paicer/edits.py` | Replacing a plan file safely, with a backup |
| `src/paicer/formatters/`, `render.py` | Markdown and HTML documents |
| `src/paicer/sync.py`, `review_data.py` | Selecting workouts for Garmin, and collecting activities for a review |
| `src/paicer/integrations/` | Everything that is specific to Garmin |
| `src/paicer/data/` | The plan format and the exercise lists |
| `plugins/paicer/` | The plugin, with copies of the guides made by `scripts/build_skills.py` |
| `guides/` | Coaching rules and plan authoring, the originals |
| `evals/` | Trials of the skills with a real assistant |

## Website and visual identity

GitHub Pages publishes `site/` directly from main. The [visual identity guide](brand/README.md) covers the website and iPhone app and links to the shared artwork and colors.

## Plans name no service

A plan describes training, not Garmin workouts. It keeps the athlete's own units and Paicer's own words, such as `work`, `rpe` and `sec_per_km`. The one exception is `delivery.garmin.enabled`, which only says whether to send a workout.

Garmin's field names, ids and unit rules live in `integrations/`. They change without notice and are full of surprises, listed in [garmin-api.md](garmin-api.md). Keeping them there means a plan never has to change because Garmin did, and an app without Garmin can read the same file.

`src/paicer/data/plan-v1.schema.json` defines the format. It is a public contract: other apps read it, and installed plugins link to that path, so the file does not move. A field that JSON Schema cannot check, such as week numbering, is checked in the core.

## Strength exercises

Plans name exercises by id, such as `barbell_back_squat`. There are 1,846 of them. `exercises.json` gives each id a name and a category, and `garmin-exercises.json` gives its Garmin category and name.

- `scripts/generate_exercises.py` makes both files from Garmin's FIT SDK, because Garmin Connect does not offer the list. The SDK is only needed for that, so it is not installed with Paicer.
- An id never changes or disappears, because plans store it. The script refuses to write a file that would break one.
- A wrong name uploads without an error and shows as a generic exercise on the watch. That is why the check refuses unknown ids and suggests the closest one.
- Plans prescribe effort (`rpe`) by default. A fixed load goes out of date as the athlete gets stronger.

## The Rust core

`core/` holds every plan rule: reading YAML, the plan check, dates, exercise lookup, units and the short texts. It is written in Rust so the CLI and the iPhone app share one copy. Python keeps what belongs to a computer: commands, settings, files, documents and Garmin.

| Function | Returns |
|---|---|
| `check` | Every problem in a plan |
| `open` | The problems, or the plan with a `computed` object wherever a date or text has to be worked out |
| `check_outline` | Differences from the schedule accepted for a new plan |
| `outline_dates` | The first and last day of an outline, such as `Jan 4 – Feb 28` |
| `history_conflicts` | Ticked workouts and weeks with a check-in that an edited file would change |
| `compare` | Changes grouped by week, or problems with the plans or training history |
| `show` | What `paicer plan show --json` prints |
| `drafted` | Which weeks of a half-written plan are finished, and its text up to there |
| `expand` | A draft in the short form as an ordinary plan, with its finished weeks and problems |
| `search`, `categories`, `in_category`, `suggest` | Exercise ids and the closest match |
| `convert` | A distance, time, weight, speed or pace in another unit |

Text goes in, and plans and problems come out as JSON text, which keeps the connection to each language small. The core reads no files, network or settings. It builds in the plan format and exercise list from `src/paicer/data/`.

An opened plan carries a `computed` object next to the fields it describes. The plan format allows no such field, so it cannot clash, and it is never written to a file.

| On | Values in `computed` |
|---|---|
| Phase | `dates` |
| Week | `start`, `end`, `dates` |
| Workout | `date`, `date_text`, `lines`, `exercise_names`, `summary`, `key_fact`, `sport`, `garmin_sync` |
| Step, except a repeat | `label` and `text`, such as `Warm-up` and `2 km · heart rate zone 2`, and `effort` if it has an `rpe` |
| Exercise | `name`, `text` |
| `race_strategy` | `cap_release` |

**Reading YAML** is the delicate part. Paicer first used PyYAML, which follows YAML 1.1, where an unquoted `5:10` is the number 310. The `saphyr-parser` library follows YAML 1.2. `core/src/yaml.rs` uses the library for the syntax, applies the older rules for values and refuses what PyYAML refuses, so plans keep their meaning. It is written for one exact version of the library, so read what changed before updating it.

The core refuses a few things PyYAML accepts, and names the line:

- quoted text or bracketed items that continue with too little indentation
- hidden characters: the Unicode line breaks U+0085, U+2028 and U+2029, or a byte order mark in the middle of a file
- plans nested more than 100 levels deep, or that aliases expand past a million values
- whole numbers over 38 digits
- an alias used as a key without a space before the colon: `*name: 1`. `*name : 1` works
- emoji written as pairs of codes, such as `"\ud83c\udfc3"`, which PyYAML reads but cannot save again

It also returns the problem `internal_error` for a bug of its own, so it cannot end the program that uses it, and stops suggesting names after 200 different unknown exercises in one plan, to stay fast.

**The short form** is how Coach in the iPhone app writes a plan, because ChatGPT needs most of the time for the text itself. `core/src/recipe.rs` turns it into an ordinary plan. It is not part of the plan format: no file holds it, and the plan check refuses it.

- A draft starts with `recipe: 1`. A week can define `templates`: a workout with `params`, and `$km` where a value goes. In that week and later ones, `[easy, 8]` stands for the whole workout. Everything else is written as in any plan, so a one-off workout stays readable and one week never depends on arithmetic from another.
- Values are put in after the YAML is read, once. A value can't add fields or name another parameter.
- A workout from a template gets an id such as `w3-easy`, and a second one of the same name in a week gets `(2)`. Ids and names someone wrote never change.
- The result is written as new YAML and goes through the same check as every plan. Problems name the place in the plan, which has the same phases, weeks and workouts as the draft.
- An ordinary plan passes through `expand` unchanged.

**Saved cases** in `core/tests/cases/` hold plans with the answers the core must give, and the documents for the example plans. Every language reads the same files. The answers come from before the rules moved to Rust, so they also prove that the move changed nothing. After changing a rule on purpose, run `scripts/save_cases.py` and check that only the cases you meant to change did. Another test damages plans at random and makes sure the core always answers with a problem, never with a crash.

**From Swift**, the same functions are `checkPlan`, `openPlan`, `comparePlans`, `checkOutline`, `historyConflicts`, `outlineDates`, `showPlan`, `draftedPlan`, `expandDraft`, `searchExercises`, `exerciseCategories`, `exercisesIn`, `suggest` and `convert`, in the package `PaicerCore`. UniFFI generates the Swift code, and can do the same for Kotlin. `scripts/build_swift.py` builds the package for iPhone and the simulator, and Git ignores the result. The package has its own `Cargo.lock`, so its libraries never reach the Python package.

## The iPhone app

`ios/` is a SwiftUI app for iOS 17 and later. It shows the example plans from `examples/` or a plan file made by the CLI, and lets athletes create and adjust a plan using their own ChatGPT account. It has no server and uses no other libraries.

It holds no plan rules. `Plan.swift` gives Swift names to what `openPlan` returns, so every check, date and step text comes from the core. The app uses those dates to choose the current week and show check-in invitations.

| Screen | Shows |
|---|---|
| Welcome | What Paicer does, with a sample week, **Create your plan**, **See example plans** and **Open a plan file**. The first screen until there is a plan |
| Example plans | The examples, with weekdays instead of dates |
| Week and Plan | Your own plan opens on the current week, marks today and shows completion. Each day is one box, with an icon for the sport and only key facts, such as a pace. Examples have no ticks or Coach tab |
| Workout | Steps, legs or exercises, the race strategy, the description and the same checkmark as on Week |
| Coach | A conversation about the active plan, weekly check-ins and proposed changes |
| Create your plan | Connecting ChatGPT, with a link to the computer version for people who can't, the chat, the outline and blocks that fall into place while the plan is built |
| Settings | Starting a new plan, example plans, opening or sharing a file, undoing the last change, ChatGPT, privacy, and a link to the website's steps for a Garmin watch, because only a computer can send workouts |
| Your plan | What is wrong when the plan file no longer works, with a way out |

The look follows the [visual guide](brand/README.md), light or dark like the phone. `Theme.swift` holds its colors.

`PlanStore.swift` keeps the files:

| What | Where |
|---|---|
| Current plan | `Plan.yaml` in the app's folder, visible in the Files app |
| Plans it replaced | `Old plans/` next to it |
| Last version without problems | Private app storage |
| Conversation and draft, and the conversation behind the last plan made here | `Coach/` in private app storage, left out of backups |
| Active plan instance, ticks, finished check-ins, recent messages and undo | Private `Coach/Training.json`, excluded from backups |
| ChatGPT sign-in | Keychain, on this phone only |

The app reads the plan again whenever it comes to the front, because the file can be changed from outside. Before carrying training history over to a changed file with the same ID, the core compares the last good version with the new one. Unlike Coach, the athlete may correct earlier days there. Only ticked workouts have to stay the same, and weeks with a check-in have to keep their dates. A last good version that is missing or no longer valid blocks nothing. A conflict names the workouts and weeks, and keeps both versions available. The athlete can restore the last good version or open the edited file as a fresh plan. While history is unavailable, the comparison and the update of the last good copy wait. Nothing replaces a plan before a copy of it is kept.

### Following a plan

Opening or creating a plan starts a fresh instance even when its public ID repeats. A week can be ticked from its first day, in any order. Each tick records a workout ID and the time on the phone. Double sessions are independent, and the YAML stays unchanged. If private history cannot be read, the plan stays visible while checkmarks and Coach pause until a retry succeeds. If a new plan opens while storage is unavailable, a flag in app settings tells the next launch to start fresh even for a repeated ID. Restoring the last good version reloads its history. Week counts all sessions. A check-in appears on Sunday or when all required workouts are ticked. It stays below the workouts, also in the next week, until the athlete replies or a newer one replaces it. Coach can start a check-in for any week that has begun and has none yet. A week counts as done once the athlete replies.

`Review` uses the same connection and composer as creation, with the plugin's bundled `review-progress` instructions for self-reports. Opening a check-in asks about effort locally. Sending a message includes the current YAML with its reviews, completed IDs, today's date and up to 40 recent messages. An unticked session has unknown status. Coach discusses what differed and next week's constraints, with no Garmin access.

The only tools available here read guides, find exercise IDs and propose exact text replacements. Creation tools cannot run here. The app applies each replacement once to a private in-memory copy. Rust checks both plans, resolves YAML aliases and dates and compares sessions by week and workout ID, including changed fields that summaries omit. It checks both sides to prevent additions, moves and removals from rewriting earlier days, past weeks or ticked sessions. A review note can still describe a past week. Notes are compared in order within their own week. A tick during a conversation invalidates a proposal but leaves ordinary replies available for the same plan instance.

The card comes from that comparison, in the words the app uses for workouts, such as `20 min → 25 min`. A changed description is only named when something else changed too. Numbers that round to the same text are shown in full. **Show in plan file** has every changed line. **Keep as is** discards it. Only **Save change** writes the previewed bytes. The instance, date, checkmarks and original bytes must still match. The store coordinates the write with Files, archives the current file in `Old plans` and replaces it atomically. Undo uses a private copy of the previous bytes, repeats the history checks and archives the version it replaces. Starting another plan clears undo.

### Creating a plan

`Coach` runs the conversation. It sends the plugin's own create-plan skill, bundled from `plugins/paicer/`, with `Coach/App.md` in front. That text says which tool replaces which command. So changing the skill changes the app too.

1. Coach asks questions, then shows an outline as a card. While the athlete reads it, Coach already writes a draft for it. See [writing ahead](#writing-ahead).
2. Only a tap on **Build this plan** makes a plan. The app enforces this: before the tap nothing is shown or saved, and `finish_plan` is not offered and is refused. Typing anything, even "yes", is no agreement. Without a card on the screen, all the tools that write are refused.
3. Coach writes the short form. The app hands it the guides it needs and `Coach/Short.md`, which explains the short form, because each file it asks for itself is another request. The app keeps the text for corrections and for going on, and saves only the plan the core makes from it. After three failed checks in a row it asks for an ordinary plan instead, which always works too, also in older conversations. While Coach writes, the core says which weeks are finished, and after the tap the app saves them. After an interruption the athlete can continue from there. Building never goes on by itself.
4. The core checks each draft. A new outline carries the week count, first Monday, ordered training slots and units that the app uses to show the card. Rust checks the expanded draft against these values after writing and again before saving, including any phase overrides. Older saved outlines with only display text still use ordinary validation. Only a plan without problems can be finished, and `PlanStore` keeps the plan it replaces.

Coach's tools read the skill's guides, look up exercises and change the draft. None of them reaches the network, other files or Garmin. Coach stops after 40 requests for one message, or 5 checks in a row that don't get better.

`ChatGPT/` talks to OpenAI, following [its open-source sign-in](https://developers.openai.com/siwc/token-sharing-open-source):

- `SignIn` opens OpenAI's page, which returns to an address on the phone itself, `127.0.0.1`. The ID token's signature is checked before anything is saved. Access lasts an hour and is renewed when needed.
- ChatGPT lists every new registration as another app, so the registration stays after disconnecting.
- `OpenAI` sends the whole conversation each time, because OpenAI is told to keep nothing. It uses the first model OpenAI lists for the account. Many usual settings are refused there, so check OpenAI's list of limits before adding one.
- OpenAI accepts tools only inside a `namespace`. The draft goes to a tool that takes plain text, which is why it can be read while it arrives.

Tests never contact OpenAI. `ios/Answers/` holds the answers they play instead. Before adding a recorded one, replace every ID, encrypted text and account value with `x`.

#### Writing ahead

Writing takes most of a minute, so it starts when the card appears. `Coach` keeps the conversation as it was at that moment (`beforeWriting`) and shows and saves only that. Everything Coach does behind the card stays in memory.

| What happens | Then |
|---|---|
| The tap | The early draft becomes the ordinary one, also in the middle of a sentence. If it is complete and passed the check, the plan opens without another request |
| The first typed letter, closing the screen, starting over, another account | Writing stops and the draft is thrown away. A later tap starts from nothing |
| Another outline | A new draft, which never sees the one before |
| A problem, such as a usage limit or a lost connection | Nothing shows before the tap. Afterwards Coach goes on from the finished weeks, or starts again if there are none |
| Another app comes to the front | Nothing is thrown away. If iOS ends the connection, it is a problem like any other |
| The app was closed, or the conversation comes from an older version | Nothing is written before the tap |

An outline that is turned down costs the athlete some of their ChatGPT usage.

#### The building screen

`BuildProgress` turns what arrives into a line of text and a share of the time: looking up exercises, writing the first week, each phase by its name, then the check. The first week counts for several others, because the reusable workouts are written there. `Pace` moves the blocks steadily between these signals. Both only describe, and nothing depends on them. The blocks form the shape of a plan, but none stands for a week or a workout. With Reduce Motion they fade in.

### Building and testing it

`Config.xcconfig` holds the app ID and version. Your own `Local.xcconfig`, which Git ignores, holds the Apple team ID needed to run on a phone: `DEVELOPMENT_TEAM = <your team ID>`. Run `scripts/build_swift.py` before opening the project in Xcode, and again after changing the core. With `--app` it also runs the app's quick tests in a simulator, and with `--taps` it taps through the app. GitHub does not run the tap tests, because they are slow and unreliable there, so run `--taps` before a release or a large change to the screens. The saved cases run inside the app too, so running `PaicerTests` on a phone checks the core there.

In debug builds, `-plan <example id>` and `-today <date>` start the app with that plan and day in temporary folders. `-answers <folder>` plays the answers in that folder instead of asking ChatGPT, `-connected yes` skips connecting, and `-slowly yes` lets you watch a plan being built.

Debug builds also measure each build from the tap (`BuildTimes`): when the draft, the first week and the plan are there, how long Coach wrote ahead, and every request with its tokens. A time below zero was before the tap. The log holds only numbers and tool names. Read it from a simulator with `xcrun simctl spawn booted log show --last 10m --predicate 'subsystem == "fit.paicer"'`. Recorded answers show what Coach does, not how fast it is.

## Packages and releases

`maturin` builds the package. PyPI gets one build per system, so nobody needs Rust on a Mac with an Apple chip, on Windows (Intel/AMD) or on common Linux systems (Intel/AMD and ARM). Each build works on Python 3.12 and later. Other systems build from the source package, which needs Rust.

`scripts/check_packages.py` requires that a package contains the tracked source files and nothing else, so local settings and athletes' plans can never leak into a release. It then installs the package in an empty environment and uses it.

Pull requests run the Rust checks on Linux and the Python tests and package checks on Linux and Windows. GitHub's Macs are often not free, so the Mac checks and the iPhone app's quick tests run only after a merge. The tap tests run only on your own Mac. If no Mac is free for 15 minutes, GitHub cancels the job and `retry.yml` starts it again, for up to six hours. It never repeats a test that failed. For a small change to the app, build it and try it on a phone. Run `python3 scripts/build_swift.py --app --taps` on a Mac before a release or a large change. The job named `test` passes only if all of them do, and it protects `main`. When only `docs/`, `site/`, `README.md` or `CHANGELOG.md` change, all of these are skipped, also after the merge, and so is the automatic review. `test` still runs and checks that decision. A release builds and tries every package on its own system, then uploads all of them together or none. The steps are in [releasing.md](releasing.md).
