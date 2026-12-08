#!/usr/bin/env bash
# Same behaviour as OpenTTD/actions/annotation-check, plus: annotations caused by the
# GitHub-hosted runner infrastructure (queue timeouts, capacity limits, token/permission
# hiccups) are reported but do not fail the workflow. Real annotations (compiler warnings,
# test failures, linters) still fail it.
set -euo pipefail

repo="${GITHUB_REPOSITORY:?}"
run_id="${GITHUB_RUN_ID:?}"

# Patterns that describe a broken/overloaded runner rather than a problem with our code.
infra_re='not acquired by Runner|capacity constraints|shutdown signal|runner.*(lost|disconnect)|The operation was canceled|automatically failed because it uses a deprecated|Service Unavailable|Bad Gateway'
# Our own failure message: a previous attempt of this very job shows up as an annotation
# on this run, and must not be counted as a finding.
self_re='[0-9]+ annotation\(s\) found'

suite_id=$(gh api "repos/$repo/actions/runs/$run_id" --jq '.check_suite_id')

count=0
echo "Overview of jobs:"
while IFS= read -r check_run_id; do
  [ -n "$check_run_id" ] || continue
  name=$(gh api "repos/$repo/check-runs/$check_run_id" --jq '.name')
  echo "::group::$name"
  while IFS=$'\t' read -r path line level message; do
    [ -n "${path:-}" ] || continue
    entry="${path}:${line} - ${message}"
    if [[ "$path" == ".github" && ( "$level" == "warning" || "$level" == "notice" ) ]] \
       || [[ "$message" =~ $infra_re ]] \
       || [[ "$message" =~ $self_re ]]; then
      echo "${entry} (ignored)"
    else
      echo "$entry"
      count=$((count + 1))
    fi
  done < <(gh api --paginate "repos/$repo/check-runs/$check_run_id/annotations" \
             --jq '.[] | [.path, (.start_line // 0 | tostring), .annotation_level, .message] | @tsv')
  echo "::endgroup::"
done < <(gh api --paginate "repos/$repo/check-suites/$suite_id/check-runs" \
           --jq '.check_runs[] | select(.output.annotations_count > 0) | .id')

if [ "$count" -eq 0 ]; then
  echo "No annotations found"
else
  echo "::error::${count} annotation(s) found"
  exit 1
fi
