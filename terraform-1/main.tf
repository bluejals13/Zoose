terraform {
  required_version = ">= 1.6.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = "ap-northeast-2"
}

variable "project_name" {
  type    = string
  default = "svc-api"
}

variable "env" {
  type    = string
  default = "prod"
}

variable "rate_limit_per_5m" {
  type    = number
  default = 2000
}

variable "managed_rules_override_count" {
  type    = bool
  default = true # 초기 검증 단계에서는 true, 안정화 후 false로 전환
}

resource "aws_wafv2_web_acl" "this" {
  name  = "${var.project_name}-${var.env}-waf"
  scope = "REGIONAL"

  default_action {
    allow {}
  }

  # 10: IP 단위 과도한 요청 차단 (Rate-based rule)
  rule {
    name     = "rate-limit-per-ip"
    priority = 10

    action {
      block {}
    }

    statement {
      rate_based_statement {
        limit              = var.rate_limit_per_5m
        aggregate_key_type = "IP"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${var.project_name}-${var.env}-rate-limit"
      sampled_requests_enabled   = true
    }
  }

  # 20: AWS Managed Common Rule Set
  rule {
    name     = "aws-common-rule-set"
    priority = 20

    override_action {
      dynamic "none" {
        for_each = var.managed_rules_override_count ? [] : [1]
        content {}
      }
      dynamic "count" {
        for_each = var.managed_rules_override_count ? [1] : []
        content {}
      }
    }

    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesCommonRuleSet"
        vendor_name = "AWS"

        # 특정 오탐 룰만 예외 처리하고 싶을 때 활용
        rule_action_override {
          name = "SizeRestrictions_BODY"
          action_to_use {
            count {}
          }
        }
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${var.project_name}-${var.env}-common"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${var.project_name}-${var.env}-web-acl"
    sampled_requests_enabled   = true
  }
}

output "web_acl_arn" {
  value = aws_wafv2_web_acl.this.arn
}