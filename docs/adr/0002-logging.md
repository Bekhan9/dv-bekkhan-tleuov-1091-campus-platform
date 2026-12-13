# 0002 - Ship pod logs to CloudWatch

Use Fluent Bit on both nodes to tail container logs. The application supplies
JSON and request IDs. CloudWatch retains logs for seven days for diagnosis.
A self-hosted Loki stack would consume additional cluster resources and would
differ from the assigned logging stack.
