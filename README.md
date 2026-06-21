# Observability and testing pipeline

**AWS reference architecture** · Terraform IaC · 99.9% SLA enforcement

---

## What this is

A full observability stack built for a B2B SaaS company with enterprise clients and contractual 99.9% uptime SLAs. The problem was not system reliability — it was detection. Three outages in six months were each reported by customers before the engineering team knew anything was wrong.

The architecture delivers three things: detect outages before customers do, provide enough diagnostic context to act immediately, and route alerts to the right person in under two minutes.

---

## Architecture overview

![Architecture diagram](./docs/architecture.png)

Three pillars, one composite alarm:

| Pillar | Purpose | Services |
|--------|---------|----------|
| Synthetic monitoring | Proactive detection — simulates user journeys every 60s | CloudWatch Synthetics, S3 |
| Structured logging + tracing | Diagnostic context at alert time | CloudWatch Logs, X-Ray |
| Alerting pipeline | Fast, routed, actionable notifications | CloudWatch Alarms, SNS, PagerDuty |

---

## Architectural decisions

### 1. Synthetic monitoring over reactive alerting

**Finding:** The client's three outages were customer-reported. Their only monitoring was EC2 CPU alerts — a lagging indicator that fires after a problem has already manifested, not before.

**Decision:** CloudWatch Synthetics Canaries run every 60 seconds, hitting the homepage and API health endpoint from outside the infrastructure. They simulate exactly what a customer does. A canary failure at T+0 triggers an alert at T+1 minute — before any customer can notice and call.

**Why this changes the dynamic:** Reactive alerting (CPU, memory, error logs) tells you something went wrong. Synthetic monitoring tells you the customer experience is degraded right now, even when your infrastructure metrics look normal.

---

### 2. Sub-2-minute detection target derived from SLA maths

**Finding:** Enterprise contracts carry a 99.9% uptime SLA. Discovery confirmed breach triggers service credits and the largest client (30% of ARR) had already complained twice.

**Decision:** 99.9% uptime = 43.2 minutes of allowable downtime per month. With a detection-to-page target of under 2 minutes, the engineering team has 41 minutes remaining to diagnose and resolve before breaching SLA. Every alarm threshold in this architecture is calibrated against that budget.

**Consequence of slow detection:** At a 10-minute detection time, a single incident burns 23% of the monthly SLA budget before anyone starts investigating.

---

### 3. Structured JSON logging as a prerequisite, not an afterthought

**Finding:** CloudWatch and X-Ray can only surface what the application emits. Unstructured text logs cannot be queried, cannot generate metrics, and cannot be correlated across services.

**Decision:** This architecture assumes applications emit structured JSON logs with consistent fields on every request — timestamp, level, service, traceId, action, durationMs, statusCode, error. CloudWatch Logs metric filters extract ApplicationErrorCount and RequestDurationMs directly from log fields. Log Insights queries are pre-saved for the ops team.

**The SA boundary:** Structured logging requires an application code change. This was documented explicitly as a prerequisite during discovery — the infrastructure cannot compensate for unstructured logs.

---

### 4. X-Ray for distributed tracing, not just logging

**Finding:** The client runs multiple ECS services. When latency spikes, log correlation across services is manual and slow — engineers were spending significant time just figuring out which service was the problem.

**Decision:** X-Ray SDK instrumented at the application layer propagates a trace ID across every service call. The X-Ray service map shows exactly where in a request chain latency or errors are occurring. Canaries run with active tracing enabled — a failed canary produces a complete trace showing which downstream call failed.

**Operational impact:** A p99 latency alert arrives with a trace ID. The engineer clicks through to X-Ray, sees the payment service taking 4.2 seconds, and acts — without spending 20 minutes grepping logs.

---

### 5. Composite alarm for SLA breach risk

**Finding:** Multiple independent alarms create noise. On-call engineers receiving 6 simultaneous alerts spend time triaging the alert list instead of fixing the problem.

**Decision:** Individual alarms (error rate, canary failures, task count) feed into a single composite alarm — `sla-breach-risk`. This fires when any customer-facing indicator is degraded. PagerDuty receives one page with the composite alarm name. The engineer opens the dashboard and sees the full picture immediately.

**Trade-off:** The composite alarm reduces alert fatigue but means a single page may represent multiple simultaneous failures. The dashboard is designed to surface all active alarms in one view.

---

### 6. p50/p95/p99 latency tracked separately

**Finding:** Average latency is a misleading metric for SLA purposes. An average of 200ms can mask a p99 of 8 seconds — meaning 1% of users are experiencing an unusable product.

**Decision:** The dashboard tracks p50, p95, and p99 response times independently. The alarm threshold is set at p99 > 2000ms. Enterprise clients notice tail latency, not averages.

---

### 7. CloudTrail excluded from the monitoring pillar

**Finding:** CloudTrail records AWS API calls — infrastructure changes, IAM actions, S3 bucket modifications. It is an audit and compliance tool, not an application monitoring tool.

**Decision:** CloudTrail is enabled at the account level (assumed pre-existing) but is not part of this observability stack. Including it in the monitoring pillar would conflate audit logging with operational alerting — two different concerns with different consumers (security team vs. ops team).

---

## Repository structure

```
terraform/
├── providers.tf
├── variables.tf
├── modules/
│   ├── synthetics/     # CloudWatch Canaries — synthetic monitoring
│   ├── logging/        # CloudWatch Logs, X-Ray, metric filters, saved queries
│   ├── alarms/         # CloudWatch alarms + composite alarm
│   ├── alerting/       # SNS topic, PagerDuty + email subscriptions
│   └── dashboard/      # CloudWatch operational dashboard
└── environments/
    └── prod/           # Wires all modules — pass existing infra identifiers
```

---

## Deployment

This stack attaches to existing infrastructure. You need four identifiers from your running environment before applying:

```bash
cd environments/prod

terraform init

terraform apply \
  -var="alb_arn_suffix=app/your-alb-name/abc123" \
  -var="ecs_cluster_name=your-cluster" \
  -var='ecs_service_names=["api","worker","scheduler"]' \
  -var="rds_cluster_identifier=your-aurora-cluster" \
  -var="canary_endpoint=https://your-app.com" \
  -var="pagerduty_integration_key=your-key" \
  -var="ops_email=ops@yourcompany.com"
```

**Application prerequisites before deploying:**
- Applications must emit structured JSON logs to CloudWatch Logs
- X-Ray SDK must be instrumented in each service
- A `/health` endpoint must return HTTP 200 when healthy

---

## Alert anatomy

Every alert routed to PagerDuty includes:

```
ALARM: saas-platform-prod-sla-breach-risk
State: ALARM
Reason: alb-5xx-rate exceeded 1% for 2 consecutive minutes
Metric: 3.4% error rate at 16:14 UTC
Dashboard: https://eu-west-1.console.aws.amazon.com/cloudwatch/...
```

The on-call engineer opens the dashboard, sees the X-Ray trace ID in CloudWatch Logs, and has full diagnostic context within 90 seconds of the alert firing.

---

## Cost estimate (prod)

| Service | Configuration | Monthly est. |
|---------|--------------|-------------|
| CloudWatch Synthetics | 2 canaries × 1/min | ~$10 |
| CloudWatch Logs | 10GB ingestion + storage | ~$25 |
| CloudWatch Metrics | Custom metrics + alarms | ~$15 |
| X-Ray | 100k traces/month | ~$5 |
| SNS | Alert notifications | ~$1 |
| **Total** | | **~$56/month** |

*Full observability for under $60/month. The cost of a single enterprise client SLA breach in credits will typically exceed a year of this stack.*

---

## What this does not cover

- **PagerDuty on-call schedule configuration** — escalation policies and rotation schedules are configured in PagerDuty, not Terraform
- **Application instrumentation** — structured logging and X-Ray SDK require code changes in the application layer
- **Log-based anomaly detection** — CloudWatch Anomaly Detection is a natural next addition for dynamic thresholds
- **Multi-region observability** — this stack monitors a single region; cross-region aggregation requires CloudWatch cross-account observability configuration

---

## Skills demonstrated

- Observability architecture — three-pillar design (synthetic, logging/tracing, alerting)
- SLA requirement translation — 99.9% uptime → sub-2-minute detection threshold
- CloudWatch Synthetics canary scripting
- Distributed tracing with AWS X-Ray
- CloudWatch composite alarms and metric math
- SNS + PagerDuty alerting pipeline
- Operational dashboard design

---

*Built as part of an independent solutions architect portfolio. Scenario based on a B2B SaaS incident detection engagement simulation.*
