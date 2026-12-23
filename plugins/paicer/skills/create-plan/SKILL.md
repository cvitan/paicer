---
name: create-plan
description: Create or edit a Paicer training plan for running, cycling, swimming, triathlon or strength. Use for new training blocks, schedule changes or agreed workout adjustments.
compatibility: Requires local files, a shell and paicer CLI >=0.4.0 with validate, plan show, plan apply and sync --dry-run. Garmin requires network and user authentication.
---

# Create or edit a Paicer plan

Keep the conversation focused on the plan. Use the athlete's language and units. A request for advice or a preview authorizes no changes to the active plan.

Read [Working with plans](references/working-with-plans.md) first and follow its safety and agreement rules. For an existing plan go directly to **Edit**.

## Learn only what is missing

Reuse details already supplied. Ask one short question at a time when a choice changes the prescription. Start with the goal and sports, then establish the available days, recent sustainable volume, experience, constraints and preferred units. Ask about relevant limitations without soliciting diagnoses. Avoid prescribing around unresolved pain.

- **Race goal** — establish event date, distance, previous experience and recent results. Explain feasible duration and start date. Count from a Monday and verify the race lands in the intended week. If time is short, discuss a smaller goal instead of compressing training.
- **No event** — agree a block length, start date and measurable goal. Omit race questions and taper unless relevant.
- **Running** — ask about the usual easy effort or pace and longest recent run. Convert known results yourself. If the athlete isn't running yet, ask how long they can comfortably walk and whether they've tried short jogs recently. Use that baseline to agree on walking or run/walk sessions for week one.
- **Cycling** — check power meter availability before using watts. Ask about easy effort or known zones otherwise.
- **Pool swimming** — ask about pool length, units and tracking. Explain automatic stroke counting versus manually marking drill segments.
- **Strength** — read [Strength coaching](references/strength-coaching.md). Establish goal, equipment, experience and lifting frequency. For mixed plans agree which goal takes priority and separate demanding sessions where possible. A strength-only block needs no race or easy pace.
- **Device** — ask about Garmin only if structured workouts are relevant. “Don't sync” means leave Garmin untouched. Keep structured steps available for later sync. Use `delivery: {garmin: {enabled: false}}` for structured sessions the athlete wants kept off Garmin.

## Build

1. Summarize the proposed schedule, priorities, duration, units and destination. Get agreement before writing a new file or changing preferences. Answers to your questions are not agreement, and neither is a start date, a file name or a new goal. If a reply has no clear yes, show the outline updated with what it added and ask again. Start drafting only after that yes. Offer a new path under the athlete's control. Never overwrite a file as a new plan.
2. Read [Plan authoring](references/plan-authoring.md) and the relevant [metric](references/reference-metric.yaml) or [imperial](references/reference-imperial.yaml) example. Treat examples as syntax references. Adapt progression, recovery and phase structure to this athlete.
3. Draft the YAML in a temporary file, never at the agreed path. Number weeks consecutively and give every workout a unique id. Keep training slots tied to their configured weekdays, even when a slot is empty. Include readable descriptions and structured steps. Resolve every lift with `paicer exercises --search TERM`. Reuse YAML anchors only for truly identical prescriptions.
4. Run `paicer validate --plan DRAFT --json` on the draft and check it using the shared guide. Confirm days, units, dates, equipment and recovery against the agreement. Only after it passes, copy it to the agreed new path. Set `paicer config set plan ABSOLUTE_PATH` only when the athlete wants this as the active plan. Set `units` in the plan. Save agreed preferences with `paicer config set units metric` or `imperial` and, for pool swimming, `paicer config set swim_tracking auto` or `drill`.
5. Give a short first-week overview. Offer optional rendering or sync separately. Suggest a progress review after the first week.

## Edit

Inspect the relevant slots and confirm the intended change. Preserve unrelated weeks, reviews, comments and workout ids, including when a workout moves. Follow the candidate, preview and agreement procedure in the shared guide. Explain which scheduled workouts might need resync.
