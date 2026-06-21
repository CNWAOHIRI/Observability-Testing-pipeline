variable "region" {
  description = "AWS region"
  type        = string
  default     = "eu-west-1"
}

variable "environment" {
  description = "Deployment environment"
  type        = string
  default     = "prod"
}

variable "project_name" {
  description = "Project name for resource naming"
  type        = string
  default     = "saas-platform"
}

# Targets to monitor
variable "alb_arn_suffix" {
  description = "ALB ARN suffix for CloudWatch metrics"
  type        = string
}

variable "ecs_cluster_name" {
  description = "ECS cluster name"
  type        = string
}

variable "ecs_service_names" {
  description = "List of ECS service names to monitor"
  type        = list(string)
}

variable "rds_cluster_identifier" {
  description = "RDS/Aurora cluster identifier"
  type        = string
}

# SLA thresholds — derived from 99.9% uptime contractual requirement
variable "error_rate_threshold" {
  description = "ALB 5xx error rate threshold percentage"
  type        = number
  default     = 1 # Alert at 1% error rate
}

variable "latency_p99_threshold_ms" {
  description = "p99 latency threshold in milliseconds"
  type        = number
  default     = 2000
}

variable "canary_endpoint" {
  description = "Primary application endpoint for synthetic monitoring"
  type        = string
}

# Alerting
variable "pagerduty_integration_key" {
  description = "PagerDuty Events API v2 integration key"
  type        = string
  sensitive   = true
}

variable "ops_email" {
  description = "Email address for alert notifications"
  type        = string
}

variable "log_retention_days" {
  description = "CloudWatch log retention in days"
  type        = number
  default     = 90
}
