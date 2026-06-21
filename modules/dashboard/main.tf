variable "project_name"           { type = string }
variable "environment"            { type = string }
variable "region"                 { type = string }
variable "alb_arn_suffix"         { type = string }
variable "ecs_cluster_name"       { type = string }
variable "ecs_service_names"      { type = list(string) }
variable "rds_cluster_identifier" { type = string }
variable "homepage_canary_name"   { type = string }
variable "api_health_canary_name" { type = string }

locals {
  name_prefix = "${var.project_name}-${var.environment}"
}

resource "aws_cloudwatch_dashboard" "ops" {
  dashboard_name = "${local.name_prefix}-ops"

  dashboard_body = jsonencode({
    widgets = [
      # Title
      {
        type   = "text"
        x      = 0; y = 0; width = 24; height = 1
        properties = {
          markdown = "# ${upper(var.project_name)} Operations Dashboard — ${upper(var.environment)}\nSLA target: 99.9% uptime (43 minutes allowable downtime/month)"
        }
      },

      # Synthetic canary success rate
      {
        type   = "metric"
        x      = 0; y = 1; width = 12; height = 6
        properties = {
          title  = "Synthetic Canary Success Rate"
          view   = "timeSeries"
          region = var.region
          metrics = [
            ["CloudWatchSynthetics", "SuccessPercent", "CanaryName", var.homepage_canary_name, { label = "Homepage", color = "#2ca02c" }],
            ["CloudWatchSynthetics", "SuccessPercent", "CanaryName", var.api_health_canary_name, { label = "API Health", color = "#1f77b4" }]
          ]
          yAxis = { left = { min = 0, max = 100 } }
          annotations = {
            horizontal = [{ value = 100, label = "Target: 100%", color = "#2ca02c" }]
          }
        }
      },

      # ALB error rate
      {
        type   = "metric"
        x      = 12; y = 1; width = 12; height = 6
        properties = {
          title  = "ALB 5xx Error Rate %"
          view   = "timeSeries"
          region = var.region
          metrics = [
            [{ expression = "errors/requests*100", label = "5xx Error Rate %", id = "error_rate", color = "#d62728" }],
            ["AWS/ApplicationELB", "HTTPCode_Target_5XX_Count", "LoadBalancer", var.alb_arn_suffix, { id = "errors", visible = false }],
            ["AWS/ApplicationELB", "RequestCount", "LoadBalancer", var.alb_arn_suffix, { id = "requests", visible = false }]
          ]
          annotations = {
            horizontal = [{ value = 1, label = "Alert threshold: 1%", color = "#d62728" }]
          }
        }
      },

      # p99 latency
      {
        type   = "metric"
        x      = 0; y = 7; width = 12; height = 6
        properties = {
          title  = "ALB Response Time"
          view   = "timeSeries"
          region = var.region
          metrics = [
            ["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", var.alb_arn_suffix, { stat = "p50", label = "p50", color = "#2ca02c" }],
            ["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", var.alb_arn_suffix, { stat = "p95", label = "p95", color = "#ff7f0e" }],
            ["AWS/ApplicationELB", "TargetResponseTime", "LoadBalancer", var.alb_arn_suffix, { stat = "p99", label = "p99", color = "#d62728" }]
          ]
          annotations = {
            horizontal = [{ value = 2, label = "p99 alert threshold: 2s", color = "#d62728" }]
          }
        }
      },

      # ECS task health
      {
        type   = "metric"
        x      = 12; y = 7; width = 12; height = 6
        properties = {
          title  = "ECS Running Task Count"
          view   = "timeSeries"
          region = var.region
          metrics = [for svc in var.ecs_service_names :
            ["ECS/ContainerInsights", "RunningTaskCount", "ClusterName", var.ecs_cluster_name, "ServiceName", svc, { label = svc }]
          ]
        }
      },

      # RDS connections
      {
        type   = "metric"
        x      = 0; y = 13; width = 12; height = 6
        properties = {
          title  = "RDS Database Connections"
          view   = "timeSeries"
          region = var.region
          metrics = [
            ["AWS/RDS", "DatabaseConnections", "DBClusterIdentifier", var.rds_cluster_identifier, { label = "Connections", color = "#9467bd" }]
          ]
          annotations = {
            horizontal = [{ value = 80, label = "Alert threshold", color = "#d62728" }]
          }
        }
      },

      # Request throughput
      {
        type   = "metric"
        x      = 12; y = 13; width = 12; height = 6
        properties = {
          title  = "Request Throughput (req/min)"
          view   = "timeSeries"
          region = var.region
          metrics = [
            ["AWS/ApplicationELB", "RequestCount", "LoadBalancer", var.alb_arn_suffix, { stat = "Sum", period = 60, label = "Requests/min", color = "#1f77b4" }]
          ]
        }
      }
    ]
  })
}

output "dashboard_name" { value = aws_cloudwatch_dashboard.ops.dashboard_name }
output "dashboard_url"  { value = "https://${var.region}.console.aws.amazon.com/cloudwatch/home?region=${var.region}#dashboards:name=${aws_cloudwatch_dashboard.ops.dashboard_name}" }
