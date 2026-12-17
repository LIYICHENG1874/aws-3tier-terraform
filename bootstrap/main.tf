terraform {
  required_version = ">= 1.11, < 2.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

variable "region" {
  type    = string
  default = "ap-northeast-1"
}
variable "account_id" { type = string }

provider "aws" {
  region              = var.region
  allowed_account_ids = [var.account_id]
}

# Deliberately separate local state. Destroying the application cannot erase its state store.
resource "aws_s3_bucket" "private" {
  for_each = toset(["state", "releases"])
  bucket   = "opsdesk-${each.key}-${var.account_id}-${var.region}"
  tags     = { Project = "opsdesk", Usage = each.key }
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.private["state"].id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_public_access_block" "all" {
  for_each                = aws_s3_bucket.private
  bucket                  = each.value.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "all" {
  for_each = aws_s3_bucket.private
  bucket   = each.value.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

output "state_bucket" { value = aws_s3_bucket.private["state"].id }
output "releases_bucket" { value = aws_s3_bucket.private["releases"].id }
