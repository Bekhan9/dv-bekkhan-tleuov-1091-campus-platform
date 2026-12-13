#!/usr/bin/env bash
set -euo pipefail

parameters=$(jq -cn --arg sha "$IMAGE_SHA" --arg release "$RELEASE" \
  '{ImageSha: [$sha], Release: [$release]}')
command=$(aws ssm send-command --document-name "$DOCUMENT" --instance-ids "$SERVER_ID" \
  --parameters "$parameters" --query Command.CommandId --output text)
echo "SSM command: $command"

for attempt in $(seq 1 90); do
  if result=$(aws ssm get-command-invocation --command-id "$command" \
      --instance-id "$SERVER_ID" --output json 2>&1); then
    state=$(jq -r '.Status' <<< "$result")
    case "$state" in
      Pending|InProgress|Delayed|Cancelling) ;;
      *)
        jq -r '.Status, .StandardOutputContent, .StandardErrorContent' <<< "$result"
        [[ "$state" == Success ]]
        exit
        ;;
    esac
  elif [[ "$result" != *InvocationDoesNotExist* ]]; then
    printf '%s\n' "$result" >&2
    exit 1
  fi
  sleep 5
done
echo "Deployment result is still unavailable for command $command" >&2
exit 1
