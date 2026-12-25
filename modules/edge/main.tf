# CloudFront で画面を S3 から配信し、/api/* へのリクエストは内部 ALB に転送する。

variable "name" { type = string }
variable "alb_arn" { type = string }
variable "alb_dns" { type = string }
variable "frontend" { type = string }

# --- S3 ---

resource "aws_s3_bucket" "site" {
  bucket_prefix = "${var.name}-ui-"
}

# 画面を S3 から直接公開しないよう、パブリックアクセスをブロックする。
resource "aws_s3_bucket_public_access_block" "site" {
  bucket                  = aws_s3_bucket.site.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# ファイル名が同じでも内容の変更を検出できるように、ファイルごとにハッシュを計算する。
resource "aws_s3_object" "site" {
  for_each = {
    "index.html" = "text/html; charset=utf-8"
    "app.js"     = "application/javascript; charset=utf-8"
    "app.css"    = "text/css; charset=utf-8"
  }
  bucket        = aws_s3_bucket.site.id
  key           = each.key
  source        = "${var.frontend}/${each.key}"
  source_hash   = filesha256("${var.frontend}/${each.key}")
  content_type  = each.value
  cache_control = "no-cache"
}

# --- CloudFront ---

# OAC で CloudFront から S3 へのリクエストに署名する。
resource "aws_cloudfront_origin_access_control" "site" {
  name                              = "${var.name}-ui"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

# VPC オリジンを使い、CloudFront から非公開の ALB に HTTP で接続する。
resource "aws_cloudfront_vpc_origin" "api" {
  vpc_origin_endpoint_config {
    name                   = "${var.name}-api"
    arn                    = var.alb_arn
    http_port              = 80
    https_port             = 443
    origin_protocol_policy = "http-only"
    origin_ssl_protocols {
      items    = ["TLSv1.2"]
      quantity = 1
    }
  }
}

# 画面の変更や依頼の最新状態をすぐ確認できるよう、CloudFront のキャッシュを無効にする。
data "aws_cloudfront_cache_policy" "disabled" {
  name = "Managed-CachingDisabled"
}

data "aws_cloudfront_origin_request_policy" "viewer" {
  name = "Managed-AllViewerExceptHostHeader"
}

resource "aws_cloudfront_distribution" "portal" {
  enabled             = true
  default_root_object = "index.html"
  price_class         = "PriceClass_200"
  comment             = var.name

  origin {
    origin_id                = "site"
    domain_name              = aws_s3_bucket.site.bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.site.id
  }
  origin {
    origin_id   = "api"
    domain_name = var.alb_dns
    vpc_origin_config {
      vpc_origin_id = aws_cloudfront_vpc_origin.api.id
    }
  }

  default_cache_behavior {
    target_origin_id       = "site"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    compress               = true
    cache_policy_id        = data.aws_cloudfront_cache_policy.disabled.id
  }
  # 依頼の登録や更新も受け付け、認証ヘッダーや検索条件を API に転送する。
  ordered_cache_behavior {
    path_pattern             = "/api/*"
    target_origin_id         = "api"
    viewer_protocol_policy   = "https-only"
    allowed_methods          = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
    cached_methods           = ["GET", "HEAD"]
    cache_policy_id          = data.aws_cloudfront_cache_policy.disabled.id
    origin_request_policy_id = data.aws_cloudfront_origin_request_policy.viewer.id
  }
  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }
  viewer_certificate {
    cloudfront_default_certificate = true
  }
}

# CloudFront に読み取りを許可する範囲を、このディストリビューションに絞る。
resource "aws_s3_bucket_policy" "site" {
  bucket = aws_s3_bucket.site.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "s3:GetObject"
      Resource  = "${aws_s3_bucket.site.arn}/*"
      Principal = { Service = "cloudfront.amazonaws.com" }
      Condition = { StringEquals = { "AWS:SourceArn" = aws_cloudfront_distribution.portal.arn } }
    }]
  })
  depends_on = [aws_s3_bucket_public_access_block.site]
}

output "url" { value = "https://${aws_cloudfront_distribution.portal.domain_name}" }
