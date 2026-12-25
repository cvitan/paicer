#!/bin/bash
# Starts the Test workflow's Mac jobs again if GitHub had no Mac free for them.
# Leaves everything else alone, so a test that fails stays visible.
# Needs GH_TOKEN, REPO, RUN_ID, ATTEMPT and SHA. With DRY_RUN=1 it only says what it would do.
set -euo pipefail

unanswered="The job was not acquired by Runner"
jobs=$(gh api --paginate "repos/$REPO/actions/runs/$RUN_ID/attempts/$ATTEMPT/jobs" \
  --jq '.jobs[] | select(.conclusion != "success" and .conclusion != "skipped") | "\(.id) \(.conclusion) \(.name)"')

waited=0
while read -r id conclusion name; do
  # This job only sums up the others.
  if [ -z "$id" ] || [ "$name" = test ]; then continue; fi
  reasons=$(gh api "repos/$REPO/check-runs/$id/annotations" --jq '.[].message')
  if [ "$conclusion" = cancelled ] && [[ "$reasons" == *"$unanswered"* ]]; then
    echo "No machine was free for $name."
    waited=$((waited + 1))
  else
    echo "$name ended with $conclusion. Not trying again."
    exit 0
  fi
done <<< "$jobs"

if [ "$waited" = 0 ]; then echo "Nothing to try again."; exit 0; fi
if [ "$(gh api "repos/$REPO/commits/main" --jq .sha)" != "$SHA" ]; then
  echo "main has moved on, so its newer run counts."
  exit 0
fi
# GitHub's own limit.
if [ "$ATTEMPT" -gt 50 ]; then echo "GitHub allows no more than 50 reruns."; exit 1; fi
echo "Starting $waited job(s) again after attempt $ATTEMPT."
if [ -z "${DRY_RUN:-}" ]; then gh api -X POST "repos/$REPO/actions/runs/$RUN_ID/rerun-failed-jobs"; fi
