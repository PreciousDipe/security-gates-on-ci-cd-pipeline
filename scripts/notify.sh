#!/usr/bin/env bash
# Deployment notification. Always written to the job log and run summary; also emailed
# when the SMTP_SERVER, SMTP_USERNAME, SMTP_PASSWORD and EMAIL_TO secrets are set.
# Never fails the pipeline.
#
#   notify.sh <success|failure|rolled-back> <environment> <version>
STATUS=${1:-unknown}
ENVIRONMENT=${2:-unknown}
VERSION=${3:-unknown}
RUN_URL="${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-}/actions/runs/${GITHUB_RUN_ID:-}"

case "$STATUS" in
  success) ICON="✅"; TEXT="Deployed to $ENVIRONMENT" ;;
  rolled-back) ICON="⏪"; TEXT="Health check failed in $ENVIRONMENT, rolled back automatically" ;;
  *) ICON="❌"; TEXT="Deployment to $ENVIRONMENT failed (live traffic was not changed)" ;;
esac

echo "NOTIFICATION: $TEXT (version $VERSION) $RUN_URL"
[ -z "${GITHUB_STEP_SUMMARY:-}" ] || printf '### %s %s\nVersion %s - [run](%s)\n' "$ICON" "$TEXT" "$VERSION" "$RUN_URL" >> "$GITHUB_STEP_SUMMARY"

if [ -n "${SMTP_SERVER:-}" ] && [ -n "${SMTP_USERNAME:-}" ] && [ -n "${SMTP_PASSWORD:-}" ] && [ -n "${EMAIL_TO:-}" ]; then
  printf 'From: %s\r\nTo: %s\r\nSubject: %s %s\r\nContent-Type: text/plain; charset=UTF-8\r\n\r\n%s\r\n\r\nVersion: %s\r\nCommit by: %s\r\nRun: %s\r\n' \
    "$SMTP_USERNAME" "$EMAIL_TO" "$ICON" "$TEXT" "$TEXT" "$VERSION" "${GITHUB_ACTOR:-unknown}" "$RUN_URL" \
    | curl -sS --max-time 20 --ssl-reqd "smtps://$SMTP_SERVER:465" \
        --user "$SMTP_USERNAME:$SMTP_PASSWORD" --mail-from "$SMTP_USERNAME" --mail-rcpt "$EMAIL_TO" --upload-file - \
    || echo "::warning::Email notification could not be sent"
fi
exit 0
