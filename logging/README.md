# CloudWatch container logs

Apply the DaemonSet from an operator workstation with the AWS profile and SSH key configured.

```bash
source ops/cluster-env.sh
"${SSH[@]}" 'sudo k3s kubectl apply -f -' < logging/fluent-bit.yaml
"${SSH[@]}" "sudo k3s kubectl -n $NS rollout status daemonset/$NS-fluent-bit --timeout=180s"
TRACE="defence-$(date +%s)"
curl -fsS -H "X-Request-ID: $TRACE" "http://$SERVER_IP/info"
echo "$TRACE"
```

Open CloudWatch Logs Insights in us-east-1, select the project log group and use a recent time range. Substitute the exact trace printed by the command.

```text
fields @timestamp, @logStream, @message
| filter @message like /defence-REPLACE/
| sort @timestamp desc
```

The DaemonSet tails CRI logs on each node. The EC2 role can write to the existing project log group. Terraform retains the logs for seven days.
