terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = var.project_name
      Environment = var.environment
      ManagedBy   = "terraform"
    }
  }
}

variable "region"                    { type = string  default = "eu-west-1" }
variable "environment"               { type = string  default = "prod" }
variable "project_name"              { type = string  default = "saas-platform" }
variable "alb_arn_suffix"            { type = string }
variable "ecs_cluster_name"          { type = string }
variable "ecs_service_names"         { type = list(string) }
variable "rds_cluster_identifier"    { type = string }
variable "canary_endpoint"           { type = string }
variable "pagerduty_integration_key" { type = string  sensitive = true }
variable "ops_email"                 { type = string }
variable "log_retention_days"        { type = number  default = 90 }
variable "error_rate_threshold"      { type = number  default = 1 }
variable "latency_p99_threshold_ms"  { type = number  default = 2000 }

# Pillar 3 — alerting first so SNS ARN is available to alarms
module "alerting" {
  source                    = "../../modules/alerting"
  project_name              = var.project_name
  environment               = var.environment
  pagerduty_integration_key = var.pagerduty_integration_key
  ops_email                 = var.ops_email
}

# Pillar 1 — synthetic monitoring
module "synthetics" {
  source             = "../../modules/synthetics"
  project_name       = var.project_name
  environment        = var.environment
  canary_endpoint    = var.canary_endpoint
  log_retention_days = var.log_retention_days
}

# Pillar 2 — structured logging and X-Ray tracing
module "logging" {
  source             = "../../modules/logging"
  project_name       = var.project_name
  environment        = var.environment
  log_retention_days = var.log_retention_days
  ecs_service_names  = var.ecs_service_names
}

# Alarms — span all three pillars
module "alarms" {
  source                   = "../../modules/alarms"
  project_name             = var.project_name
  environment              = var.environment
  alb_arn_suffix           = var.alb_arn_suffix
  ecs_cluster_name         = var.ecs_cluster_name
  ecs_service_names        = var.ecs_service_names
  rds_cluster_identifier   = var.rds_cluster_identifier
  error_rate_threshold     = var.error_rate_threshold
  latency_p99_threshold_ms = var.latency_p99_threshold_ms
  homepage_canary_name     = module.synthetics.homepage_canary_name
  api_health_canary_name   = module.synthetics.api_health_canary_name
  sns_topic_arn            = module.alerting.sns_topic_arn
}

# Operational dashboard
module "dashboard" {
  source                 = "../../modules/dashboard"
  project_name           = var.project_name
  environment            = var.environment
  region                 = var.region
  alb_arn_suffix         = var.alb_arn_suffix
  ecs_cluster_name       = var.ecs_cluster_name
  ecs_service_names      = var.ecs_service_names
  rds_cluster_identifier = var.rds_cluster_identifier
  homepage_canary_name   = module.synthetics.homepage_canary_name
  api_health_canary_name = module.synthetics.api_health_canary_name
}

output "sns_topic_arn"        { value = module.alerting.sns_topic_arn }
output "dashboard_url"        { value = module.dashboard.dashboard_url }
output "composite_alarm_name" { value = module.alarms.composite_alarm_name }
