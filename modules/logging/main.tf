variable "project_name"        { type = string }
variable "environment"         { type = string }
variable "log_retention_days"  { type = number }
variable "ecs_service_names"   { type = list(string) }

locals {
  name_prefix = "${var.project_name}-${var.environment}"
}

# Log groups — one per ECS service
resource "aws_cloudwatch_log_group" "services" {
  for_each          = toset(var.ecs_service_names)
  name              = "/ecs/${local.name_prefix}/${each.value}"
  retention_in_days = var.log_retention_days
  tags              = { Name = "/ecs/${local.name_prefix}/${each.value}" }
}

# Application log group for structured JSON logs
resource "aws_cloudwatch_log_group" "application" {
  name              = "/app/${local.name_prefix}"
  retention_in_days = var.log_retention_days
  tags              = { Name = "/app/${local.name_prefix}" }
}

# X-Ray group — filter traces by error or high latency
resource "aws_xray_group" "errors" {
  group_name        = "${local.name_prefix}-errors"
  filter_expression = "fault = true OR error = true OR responsetime > 2"

  insights_configuration {
    insights_enabled      = true
    notifications_enabled = true
  }

  tags = { Name = "${local.name_prefix}-xray-errors" }
}

# CloudWatch Logs metric filters — extract metrics from structured JSON logs
# Error rate metric from application logs
resource "aws_cloudwatch_log_metric_filter" "error_rate" {
  name           = "${local.name_prefix}-error-rate"
  log_group_name = aws_cloudwatch_log_group.application.name
  pattern        = "{ $.level = \"ERROR\" }"

  metric_transformation {
    name          = "ApplicationErrorCount"
    namespace     = "${var.project_name}/Application"
    value         = "1"
    default_value = "0"
    unit          = "Count"
  }
}

# Latency metric from application logs
resource "aws_cloudwatch_log_metric_filter" "latency" {
  name           = "${local.name_prefix}-latency"
  log_group_name = aws_cloudwatch_log_group.application.name
  pattern        = "{ $.durationMs = * }"

  metric_transformation {
    name          = "RequestDurationMs"
    namespace     = "${var.project_name}/Application"
    value         = "$.durationMs"
    unit          = "Milliseconds"
  }
}

# CloudWatch Log Insights query — saved for ops team
# Finds top errors in the last hour
resource "aws_cloudwatch_query_definition" "top_errors" {
  name = "${local.name_prefix}/top-errors-last-hour"

  log_group_names = [aws_cloudwatch_log_group.application.name]

  query_string = <<-EOT
    fields @timestamp, service, error, action, userId, traceId
    | filter level = "ERROR"
    | stats count(*) as errorCount by error, service
    | sort errorCount desc
    | limit 20
  EOT
}

# High latency query
resource "aws_cloudwatch_query_definition" "high_latency" {
  name = "${local.name_prefix}/high-latency-requests"

  log_group_names = [aws_cloudwatch_log_group.application.name]

  query_string = <<-EOT
    fields @timestamp, service, action, durationMs, userId, traceId
    | filter durationMs > 2000
    | sort durationMs desc
    | limit 50
  EOT
}

output "application_log_group_name" { value = aws_cloudwatch_log_group.application.name }
output "service_log_group_names"    { value = { for k, v in aws_cloudwatch_log_group.services : k => v.name } }
output "xray_group_arn"             { value = aws_xray_group.errors.arn }
