#!/usr/bin/env bash
set -euo pipefail

ENVIRONMENT=${1:-production}
DAYS=${2:-30}
OUT=${3:-dora.json}
REPO=${GITHUB_REPOSITORY:?set GITHUB_REPOSITORY (owner/repo)}
SINCE=$(date -u -d "-$DAYS days" +%Y-%m-%dT%H:%M:%SZ)

deployments=$(gh api --paginate "repos/$REPO/deployments?environment=$ENVIRONMENT&per_page=100" |
  jq -s --arg since "$SINCE" 'add // [] | map(select(.created_at >= $since)) | sort_by(.created_at)')

records='[]'
while read -r id sha created; do
  [ -n "$id" ] || continue
  statuses=$(gh api "repos/$REPO/deployments/$id/statuses?per_page=100")
  commit_time=$(gh api "repos/$REPO/commits/$sha" --jq '.commit.committer.date' 2>/dev/null || echo "$created")
  records=$(jq --argjson s "$statuses" --arg id "$id" --arg sha "$sha" --arg created "$created" --arg commit "$commit_time" '
    ($s | map(select(.state == "success")) | min_by(.created_at)) as $ok
    | ($s | map(select(.state == "failure" or .state == "error")) | min_by(.created_at)) as $bad
    | . + [{
        id: ($id | tonumber), sha: $sha, created: $created, commit_time: $commit,
        result: (if $bad then "failure" elif $ok then "success" else "pending" end),
        finished: (if $bad then $bad.created_at elif $ok then $ok.created_at else null end)
      }]' <<<"$records")
done < <(jq -r '.[] | "\(.id) \(.sha) \(.created_at)"' <<<"$deployments")

jq --arg env "$ENVIRONMENT" --argjson days "$DAYS" --arg generated "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '
  def ts: fromdateiso8601;
  def median: sort | if length == 0 then null elif length % 2 == 1 then .[length / 2 | floor] else (.[length / 2 - 1] + .[length / 2]) / 2 end;
  (map(select(.result == "success"))) as $ok
  | (map(select(.result == "failure"))) as $bad
  | ($ok | map((.finished | ts) - (.commit_time | ts)) | map(select(. >= 0)) | median) as $lead
  | ($bad | map(. as $f | ($ok | map(select(.finished > $f.finished)) | min_by(.finished)) as $next
        | if $next then (($next.finished | ts) - ($f.finished | ts)) else empty end) | median) as $mttr
  | (($ok | length) / ($days / 7)) as $per_week
  | (if (($ok | length) + ($bad | length)) == 0 then null else ($bad | length) / (($ok | length) + ($bad | length)) end) as $cfr
  | {
      environment: $env, window_days: $days, generated_at: $generated,
      deployments: { successful: ($ok | length), failed: ($bad | length) },
      deployment_frequency_per_week: ($per_week * 100 | round / 100),
      lead_time_seconds: $lead,
      change_failure_rate: (if $cfr == null then null else ($cfr * 1000 | round / 1000) end),
      time_to_restore_seconds: $mttr,
      bands: {
        deployment_frequency: (if $per_week >= 7 then "Elite" elif $per_week >= 1 then "High" elif $per_week >= 0.25 then "Medium" else "Low" end),
        lead_time: (if $lead == null then "n/a" elif $lead < 86400 then "Elite" elif $lead < 604800 then "High" elif $lead < 2592000 then "Medium" else "Low" end),
        change_failure_rate: (if $cfr == null then "n/a" elif $cfr <= 0.05 then "Elite" elif $cfr <= 0.10 then "High" elif $cfr <= 0.15 then "Medium" else "Low" end),
        time_to_restore: (if $mttr == null then "n/a" elif $mttr < 3600 then "Elite" elif $mttr < 86400 then "High" elif $mttr < 604800 then "Medium" else "Low" end)
      },
      weekly: (map(select(.result == "success")) | group_by(.finished | ts | strftime("%G-W%V"))
               | map({ week: (.[0].finished | ts | strftime("%G-W%V")), deployments: length })),
      recent: (reverse | .[:10])
    }' <<<"$records" > "$OUT"

human() { jq -r 'if . == null then "n/a" elif . < 3600 then "\(. / 60 | floor) min" elif . < 86400 then "\(. / 360 | floor / 10) h" else "\(. / 8640 | floor / 10) days" end'; }

lead=$(jq '.lead_time_seconds' "$OUT" | human)
mttr=$(jq '.time_to_restore_seconds' "$OUT" | human)
weeks=$(jq -r '[.weekly[].week | "\"\(.)\""] | join(", ")' "$OUT")
counts=$(jq -r '[.weekly[].deployments] | join(", ")' "$OUT")
max=$(jq '[.weekly[].deployments] | max // 1' "$OUT")

{
  echo "## DORA metrics: \`$ENVIRONMENT\`, last $DAYS days"
  echo
  echo "| Metric | Value | DORA band |"
  echo "|---|---|---|"
  jq -r '"| Deployment frequency | \(.deployment_frequency_per_week) per week (\(.deployments.successful) successful) | **\(.bands.deployment_frequency)** |"' "$OUT"
  echo "| Lead time for changes (median, commit to live) | $lead | **$(jq -r .bands.lead_time "$OUT")** |"
  jq -r '"| Change failure rate | \(if .change_failure_rate == null then "n/a" else "\(.change_failure_rate * 100)% (\(.deployments.failed) failed)" end) | **\(.bands.change_failure_rate)** |"' "$OUT"
  echo "| Time to restore service (median) | $mttr | **$(jq -r .bands.time_to_restore "$OUT")** |"
  if [ -n "$weeks" ]; then
    echo
    echo '```mermaid'
    echo 'xychart-beta'
    echo "  title \"Successful $ENVIRONMENT deployments per ISO week\""
    echo "  x-axis [$weeks]"
    echo "  y-axis \"Deployments\" 0 --> $max"
    echo "  bar [$counts]"
    echo '```'
  fi
  echo
  echo "### Recent deployments"
  echo
  echo "| Started (UTC) | Commit | Result |"
  echo "|---|---|---|"
  jq -r '.recent[] | "| \(.created | sub("T"; " ") | sub("Z"; "")) | `\(.sha[:7])` | \(if .result == "success" then ":white_check_mark:" elif .result == "failure" then ":x:" else ":hourglass:" end) \(.result) |"' "$OUT"
} | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
