variable "project_name"              { type = string }
variable "environment"               { type = string }
variable "alb_arn_suffix"            { type = string }
variable "ecs_cluster_name"          { type = string }
variable "ecs_service_names"         { type = list(string) }
variable "rds_cluster_identifier"    { type = string }
variable "error_rate_threshold"      { type = number }
variable "latency_p99_threshold_ms"  { type = number }
variable "homepage_canary_name"      { type = string }
variable "api_health_canary_name"    { type = string }
variable "sns_topic_arn"             { type = string }

locals {
  name_prefix = "${var.project_name}-${var.environment}"
}

# ALB 5xx error rate — fires if error rate exceeds threshold for 2 consecutive minutes
resource "aws_cloudwatch_metric_alarm" "alb_5xx_rate" {
  alarm_name          = "${local.name_prefix}-alb-5xx-rate"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  threshold           = var.error_rate_threshold
  alarm_description   = "ALB 5xx error rate above ${var.error_rate_threshold}% — SLA at risk"
  treat_missing_data  = "notBreaching"

  metric_query {
    id          = "error_rate"
    expression  = "errors / requests * 100"
    label       = "5xx Error Rate %"
    return_data = true
  }

  metric_query {
    id = "errors"
    metric {
      namespace   = "AWS/ApplicationELB"
      metric_name = "HTTPCode_Target_5XX_Count"
      period      = 60
      stat        = "Sum"
      dimensions  = { LoadBalancer = var.alb_arn_suffix }
    }
  }

  metric_query {
    id = "requests"
    metric {
      namespace   = "AWS/ApplicationELB"
      metric_name = "RequestCount"
      period      = 60
      stat        = "Sum"
      dimensions  = { LoadBalancer = var.alb_arn_suffix }
    }
  }

  alarm_actions = [var.sns_topic_arn]
  ok_actions    = [var.sns_topic_arn]
  tags          = { Name = "${local.name_prefix}-alb-5xx-alarm" }
}

# ALB p99 latency — fires if p99 exceeds threshold for 2 consecutive minutes
resource "aws_cloudwatch_metric_alarm" "alb_latency_p99" {
  alarm_name          = "${local.name_prefix}-alb-latency-p99"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "TargetResponseTime"
  namespace           = "AWS/ApplicationELB"
  period              = 60
  extended_statistic  = "p99"
  threshold           = var.latency_p99_threshold_ms / 1000 # CloudWatch uses seconds
  alarm_description   = "p99 latency above ${var.latency_p99_threshold_ms}ms — user experience degraded"
  treat_missing_data  = "notBreaching"

  dimensions    = { LoadBalancer = var.alb_arn_suffix }
  alarm_actions = [var.sns_topic_arn]
  ok_actions    = [var.sns_topic_arn]
  tags          = { Name = "${local.name_prefix}-latency-p99-alarm" }
}

# ECS task count — fires if running tasks drop below desired
resource "aws_cloudwatch_metric_alarm" "ecs_task_count" {
  for_each            = toset(var.ecs_service_names)
  alarm_name          = "${local.name_prefix}-${each.value}-task-count"
  comparison_operator = "LessThanThreshold"
  evaluation_periods  = 1
  metric_name         = "RunningTaskCount"
  namespace           = "ECS/ContainerInsights"
  period              = 60
  statistic           = "Minimum"
  threshold           = 1
  alarm_description   = "ECS service ${each.value} has no running tasks — service is down"
  treat_missing_data  = "breaching"

  dimensions = {
    ClusterName = var.ecs_cluster_name
    ServiceName = each.value
  }

  alarm_actions = [var.sns_topic_arn]
  ok_actions    = [var.sns_topic_arn]
  tags          = { Name = "${local.name_prefix}-${each.value}-task-count-alarm" }
}

# Synthetic canary failure — homepage
resource "aws_cloudwatch_metric_alarm" "canary_homepage" {
  alarm_name          = "${local.name_prefix}-canary-homepage-failure"
  comparison_operator = "LessThanThreshold"
  evaluation_periods  = 2
  metric_name         = "SuccessPercent"
  namespace           = "CloudWatchSynthetics"
  period              = 60
  statistic           = "Average"
  threshold           = 100
  alarm_description   = "Homepage canary failing — customers cannot reach the application"
  treat_missing_data  = "breaching"

  dimensions    = { CanaryName = var.homepage_canary_name }
  alarm_actions = [var.sns_topic_arn]
  ok_actions    = [var.sns_topic_arn]
  tags          = { Name = "${local.name_prefix}-canary-homepage-alarm" }
}

# Synthetic canary failure — API health
resource "aws_cloudwatch_metric_alarm" "canary_api_health" {
  alarm_name          = "${local.name_prefix}-canary-api-health-failure"
  comparison_operator = "LessThanThreshold"
  evaluation_periods  = 2
  metric_name         = "SuccessPercent"
  namespace           = "CloudWatchSynthetics"
  period              = 60
  statistic           = "Average"
  threshold           = 100
  alarm_description   = "API health canary failing — backend services unavailable"
  treat_missing_data  = "breaching"

  dimensions    = { CanaryName = var.api_health_canary_name }
  alarm_actions = [var.sns_topic_arn]
  ok_actions    = [var.sns_topic_arn]
  tags          = { Name = "${local.name_prefix}-canary-api-alarm" }
}

# RDS connection count — spikes indicate connection pool exhaustion
resource "aws_cloudwatch_metric_alarm" "rds_connections" {
  alarm_name          = "${local.name_prefix}-rds-connections"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 3
  metric_name         = "DatabaseConnections"
  namespace           = "AWS/RDS"
  period              = 60
  statistic           = "Maximum"
  threshold           = 80
  alarm_description   = "RDS connection count high — risk of connection pool exhaustion"
  treat_missing_data  = "notBreaching"

  dimensions    = { DBClusterIdentifier = var.rds_cluster_identifier }
  alarm_actions = [var.sns_topic_arn]
  tags          = { Name = "${local.name_prefix}-rds-connections-alarm" }
}

# SLA burn rate — composite alarm tracking overall health
resource "aws_cloudwatch_composite_alarm" "sla_breach_risk" {
  alarm_name        = "${local.name_prefix}-sla-breach-risk"
  alarm_description = "One or more indicators suggest SLA breach risk — immediate action required"

  alarm_rule = join(" OR ", concat(
    ["ALARM(${aws_cloudwatch_metric_alarm.alb_5xx_rate.alarm_name})"],
    ["ALARM(${aws_cloudwatch_metric_alarm.canary_homepage.alarm_name})"],
    ["ALARM(${aws_cloudwatch_metric_alarm.canary_api_health.alarm_name})"]
  ))

  alarm_actions = [var.sns_topic_arn]
  tags          = { Name = "${local.name_prefix}-sla-breach-composite" }
}

output "composite_alarm_name" { value = aws_cloudwatch_composite_alarm.sla_breach_risk.alarm_name }
