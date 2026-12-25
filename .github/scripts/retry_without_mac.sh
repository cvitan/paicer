#!/bin/bash
# Starts the Test workflow's Mac jobs again while GitHub has no Mac free for them.
# Leaves everything else alone, so a test that fails stays visible.
# Needs GH_TOKEN, REPO and RUN_ID. It keeps watching the run itself, because a
# run that GitHub's own token started again does not start another workflow.
set -euo pipefail

unanswered="The job was not acquired by Runner"
run="repos/$REPO/actions/runs/$RUN_ID"

# Returns 0 if only machines were missing, 1 if anything else went wrong, and 2 if
# GitHub didn't answer.
only_waited() {
  local jobs id conclusion name reasons waited=0
  jobs=$(gh api --paginate "$run/attempts/$1/jobs" \
    --jq '.jobs[] | select(.conclusion != "success" and .conclusion != "skipped") | "\(.id) \(.conclusion) \(.name)"') || return 2
  while read -r id conclusion name; do
    # This job only sums up the others.
    if [ -z "$id" ] || [ "$name" = test ]; then continue; fi
    reasons=$(gh api "repos/$REPO/check-runs/$id/annotations" --jq '.[].message') || return 2
    if [ "$conclusion" != cancelled ] || [[ "$reasons" != *"$unanswered"* ]]; then
      echo "$name ended with $conclusion. Not trying again."
      return 1
    fi
    echo "No machine was free for $name."
    waited=1
  done <<< "$jobs"
  [ "$waited" = 1 ]
}

# A later merge that changes only documentation skips the Mac jobs, so it doesn't count.
is_replaced() {
  local id mac
  for id in $(gh api "repos/$REPO/actions/workflows/test.yml/runs?branch=main&event=push&per_page=30" \
    --jq ".workflow_runs[] | select(.id > $RUN_ID) | .id"); do
    mac=$(gh api "repos/$REPO/actions/runs/$id/jobs" \
      --jq '.jobs[] | select(.name == "swift" and .conclusion != "skipped") | .id')
    if [ -n "$mac" ]; then return 0; fi
  done
  return 1
}

while true; do
  # GitHub can be out of reach for a moment.
  state=$(gh api "$run" --jq '"\(.status) \(.conclusion) \(.run_attempt)"') || state=unknown
  read -r status conclusion attempt <<< "$state"
  if [ "$status" != completed ]; then sleep 60; continue; fi
  if [ "$conclusion" = success ]; then echo "Attempt $attempt passed."; exit 0; fi
  result=0
  only_waited "$attempt" || result=$?
  if [ "$result" = 2 ]; then echo "GitHub didn't answer."; sleep 60; continue; fi
  if [ "$result" = 1 ]; then exit 0; fi
  if is_replaced; then echo "A newer run tests this on a Mac."; exit 0; fi
  echo "Starting again after attempt $attempt."
  gh api -X POST "$run/rerun-failed-jobs" > /dev/null || echo "That didn't work. Checking again."
  sleep 60
done
