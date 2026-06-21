variable "project_name"      { type = string }
variable "environment"       { type = string }
variable "canary_endpoint"   { type = string }
variable "log_retention_days" { type = number }

locals {
  name_prefix = "${var.project_name}-${var.environment}"
}

# S3 bucket for canary artifacts (screenshots, logs, HAR files)
resource "aws_s3_bucket" "canary_artifacts" {
  bucket = "${local.name_prefix}-canary-artifacts"
  tags   = { Name = "${local.name_prefix}-canary-artifacts" }
}

resource "aws_s3_bucket_public_access_block" "canary_artifacts" {
  bucket                  = aws_s3_bucket.canary_artifacts.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "canary_artifacts" {
  bucket = aws_s3_bucket.canary_artifacts.id

  rule {
    id     = "expire-artifacts"
    status = "Enabled"
    expiration { days = 30 }
  }
}

# IAM role for canary execution
resource "aws_iam_role" "canary" {
  name = "${local.name_prefix}-canary-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy" "canary" {
  name = "${local.name_prefix}-canary-policy"
  role = aws_iam_role.canary.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "s3:PutObject",
          "s3:GetBucketLocation"
        ]
        Resource = [
          aws_s3_bucket.canary_artifacts.arn,
          "${aws_s3_bucket.canary_artifacts.arn}/*"
        ]
      },
      {
        Effect = "Allow"
        Action = [
          "cloudwatch:PutMetricData",
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = "*"
      },
      {
        Effect   = "Allow"
        Action   = "xray:PutTraceSegments"
        Resource = "*"
      }
    ]
  })
}

# Canary 1 — homepage availability check (every 60 seconds)
resource "aws_synthetics_canary" "homepage" {
  name                 = "${local.name_prefix}-homepage"
  artifact_s3_location = "s3://${aws_s3_bucket.canary_artifacts.bucket}/homepage/"
  execution_role_arn   = aws_iam_role.canary.arn
  handler              = "pageLoadBlueprint.handler"
  runtime_version      = "syn-nodejs-puppeteer-7.0"
  start_canary         = true

  schedule {
    expression          = "rate(1 minute)"
    duration_in_seconds = 0 # Run indefinitely
  }

  run_config {
    timeout_in_seconds    = 60
    memory_in_mb          = 960
    active_tracing        = true # X-Ray tracing enabled
  }

  success_retention_period = 2
  failure_retention_period = 14

  script = <<-EOT
    const synthetics = require('Synthetics');
    const log = require('SyntheticsLogger');

    const pageLoadBlueprint = async function () {
      const url = '${var.canary_endpoint}';

      const page = await synthetics.getPage();

      const response = await page.goto(url, {
        waitUntil: ['domcontentloaded'],
        timeout: 30000
      });

      if (!response) {
        throw new Error('Failed to load page: ' + url);
      }

      const statusCode = response.status();
      if (statusCode < 200 || statusCode > 299) {
        throw new Error('Homepage returned status: ' + statusCode);
      }

      log.info('Homepage check passed. Status: ' + statusCode);
    };

    exports.handler = async () => {
      return await pageLoadBlueprint();
    };
  EOT

  tags = { Name = "${local.name_prefix}-canary-homepage" }
}

# Canary 2 — API health endpoint check (every 60 seconds)
resource "aws_synthetics_canary" "api_health" {
  name                 = "${local.name_prefix}-api-health"
  artifact_s3_location = "s3://${aws_s3_bucket.canary_artifacts.bucket}/api-health/"
  execution_role_arn   = aws_iam_role.canary.arn
  handler              = "apiCanary.handler"
  runtime_version      = "syn-nodejs-puppeteer-7.0"
  start_canary         = true

  schedule {
    expression          = "rate(1 minute)"
    duration_in_seconds = 0
  }

  run_config {
    timeout_in_seconds = 30
    memory_in_mb       = 960
    active_tracing     = true
  }

  success_retention_period = 2
  failure_retention_period = 14

  script = <<-EOT
    const synthetics = require('Synthetics');
    const log = require('SyntheticsLogger');
    const https = require('https');

    const apiCanary = async function () {
      const options = {
        hostname: new URL('${var.canary_endpoint}').hostname,
        path: '/health',
        method: 'GET',
        port: 443
      };

      return new Promise((resolve, reject) => {
        const req = https.request(options, (res) => {
          if (res.statusCode !== 200) {
            reject(new Error('Health check failed with status: ' + res.statusCode));
          } else {
            log.info('API health check passed');
            resolve();
          }
        });
        req.on('error', reject);
        req.end();
      });
    };

    exports.handler = async () => {
      return await apiCanary();
    };
  EOT

  tags = { Name = "${local.name_prefix}-canary-api-health" }
}

output "homepage_canary_name"   { value = aws_synthetics_canary.homepage.name }
output "api_health_canary_name" { value = aws_synthetics_canary.api_health.name }
output "canary_artifacts_bucket" { value = aws_s3_bucket.canary_artifacts.bucket }
