variable "project_name"               { type = string }
variable "environment"                { type = string }
variable "pagerduty_integration_key"  { type = string  sensitive = true }
variable "ops_email"                  { type = string }

locals {
  name_prefix = "${var.project_name}-${var.environment}"
}

# SNS topic — alert fanout hub
resource "aws_sns_topic" "alerts" {
  name = "${local.name_prefix}-alerts"
  tags = { Name = "${local.name_prefix}-alerts" }
}

# PagerDuty subscription via HTTPS endpoint
# PagerDuty Events API v2 endpoint receives SNS notifications
resource "aws_sns_topic_subscription" "pagerduty" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "https"
  endpoint  = "https://events.pagerduty.com/integration/${var.pagerduty_integration_key}/enqueue"

  endpoint_auto_confirms = true
}

# Email subscription — secondary notification (ops team)
resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.ops_email
}

# SNS topic policy — allow CloudWatch alarms to publish
resource "aws_sns_topic_policy" "alerts" {
  arn = aws_sns_topic.alerts.arn

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowCloudWatchAlarms"
        Effect = "Allow"
        Principal = { Service = "cloudwatch.amazonaws.com" }
        Action   = "sns:Publish"
        Resource = aws_sns_topic.alerts.arn
      }
    ]
  })
}

output "sns_topic_arn"  { value = aws_sns_topic.alerts.arn }
output "sns_topic_name" { value = aws_sns_topic.alerts.name }
