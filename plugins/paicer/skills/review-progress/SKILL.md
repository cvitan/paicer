---
name: review-progress
description: Compare completed Garmin activities or an athlete’s own account with a Paicer training week or session. Discuss evidence and adjust a plan only after agreement.
compatibility: Requires local files, a shell and paicer CLI >=0.4.0 with review, validate, plan show and plan apply. Live Garmin retrieval requires user authentication and network access.
---

# Review training progress

Read [Working with plans](references/working-with-plans.md) first. Use [Plan authoring](references/plan-authoring.md) for target and unit conventions. The default is a read-only conversation. Reviewing a week does not authorize writing a note, changing a plan or syncing.

## Gather evidence

1. Use the requested week or training slot. For Garmin data run `paicer review w3`, `paicer review w3d2` or `paicer review` for the default week, with the same explicit plan throughout. Verify the returned dates with the athlete when the week may be incomplete or outside the plan. Avoid treating upcoming workouts as missed.
2. Inspect the matching `paicer plan show` scope in JSON. For a non-Garmin athlete or unavailable login, offer a self-report review. Ask what was completed, how it felt and whether the schedule changed. Label self-reported information and leave missing data unknown.
3. Week output contains `matches` and a padded activities window. Day output contains `sessions`. Check every session, including double days. Use activity IDs and the week-prefixed names. Dates alone cannot establish identity. For ambiguous matches, renamed workouts or sessions moved across weeks, ask before using a candidate. Fetch week scope for alternative candidates if needed. Count each activity at most once. Never assume unmatched, optional or not_synced means missed.
4. Inspect `intervalsStatus` or `exerciseSetsStatus`. A failed or unavailable fetch means details are unknown. Empty recorded detail does not imply a missed session. If the fields are absent, report the limitation. Never fabricate measurements or silently treat missing values as zero.

## Compare the prescription with execution

- For tempo and intervals compare INTERVAL_ACTIVE segments with planned work steps, excluding warmup, recovery and cooldown. On easy sessions use overall pace or power when appropriate. Include duration, distance, elevation, HR zones and perceived effort if available. Convert displayed units. Consider hills, weather and terrain before drawing conclusions.
- For cycling compare measured power with prescribed targets only when compatible measurements exist. For swimming establish completion and distance where reliable.
- For strength read [Strength coaching](references/strength-coaching.md). Match logged sets to the plan by `exercise`, the Paicer id. It is null when the watch reports a movement the catalog lacks. Group working sets by wktStepIndex when present. Zero reps can mean a counting failure. Null reps may indicate timed work. Treat low-confidence exercise detection as uncertain. Compare load, reps and duration in consistent units. Ask about effort and equipment changes before suggesting progression. Use only verified prior sessions for trends.
- Treat training status, load ratios, training effect and VO2max as context. Do not infer injury, detraining or a cause for a plateau from one score. Avoid diagnosis and broad lifestyle advice. For race week surface any agreed race strategy and adapt to what the athlete asks.

## Discuss before acting

Lead with the most useful observation, cite the relevant sessions and identify uncertainty. Ask a focused follow-up if it could change the recommendation. Offer a specific adjustment with affected weeks and a rationale, or explain why holding steady makes sense. Continuing unchanged is always a valid choice.

If the athlete wants a review entry, agree on its content. Keep it brief and training-specific. Exclude unrelated personal context and raw activity dumps. Under `reviews`, use week, date, notes and adjustments. Check for an existing entry for that week before appending. Confirm whether to amend it. Include only adjustments actually agreed.

For approved changes follow the shared guide's candidate and preview procedure. Preserve completed workouts and unrelated future targets. Report saved changes separately from any requested Garmin operations.
