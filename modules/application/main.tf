# 内部 ALB で API リクエストを EC2 に振り分け、Auto Scaling で必要な台数を維持する。

variable "name" { type = string }
variable "region" { type = string }
variable "ami" { type = string }
variable "capacity" { type = number }
variable "private_ids" { type = list(string) }
variable "vpc_id" { type = string }
variable "app_sg" { type = string }
variable "alb_sg" { type = string }
variable "releases" { type = string }
variable "digest" { type = string }
variable "secret" { type = string }
variable "db_host" { type = string }

# --- ALB ---

# CloudFront から VPC 内で接続できるので、ALB はインターネットに公開しない。
resource "aws_lb" "app" {
  name                       = var.name
  internal                   = true
  load_balancer_type         = "application"
  subnets                    = var.private_ids
  security_groups            = [var.alb_sg]
  drop_invalid_header_fields = true
}

# ALB が 80 番で受けたリクエストを EC2 上の Spring Boot（8080 番）に転送する。
resource "aws_lb_target_group" "app" {
  name                 = var.name
  vpc_id               = var.vpc_id
  protocol             = "HTTP"
  port                 = 8080
  deregistration_delay = 30
  # DB 障害で全台が交換対象にならないよう、アプリの応答だけを確認する。
  health_check {
    path                = "/api/health"
    matcher             = "200"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }
}

resource "aws_lb_listener" "app" {
  load_balancer_arn = aws_lb.app.arn
  protocol          = "HTTP"
  port              = 80
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}

# --- CloudWatch Logs ---

# EC2 の交換後も調査できるよう、起動ログとアプリログをここに集める。
resource "aws_cloudwatch_log_group" "app" {
  name              = "/opsdesk/${var.name}/app"
  retention_in_days = 7
}

# --- IAM ---

resource "aws_iam_role" "app" {
  name_prefix = "${var.name}-app-"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "ec2.amazonaws.com" }
    }]
  })
}

resource "aws_iam_instance_profile" "app" {
  name_prefix = "${var.name}-"
  role        = aws_iam_role.app.name
}

# EC2 にはアプリ用シークレットと JAR の読み取り、ログの送信に必要な権限を付与する。
resource "aws_iam_role_policy" "app" {
  role = aws_iam_role.app.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "secretsmanager:GetSecretValue"
        Resource = var.secret
      },
      {
        Effect   = "Allow"
        Action   = "s3:GetObject"
        Resource = "arn:aws:s3:::${var.releases}/releases/*"
      },
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:DescribeLogStreams", "logs:PutLogEvents"]
        Resource = [aws_cloudwatch_log_group.app.arn, "${aws_cloudwatch_log_group.app.arn}:*"]
      }
    ]
  })
}

# --- 起動テンプレート ---

# 交換後の EC2 でも同じ手順で起動できるよう、AMI と起動スクリプトをまとめる。
resource "aws_launch_template" "app" {
  name_prefix            = "${var.name}-"
  image_id               = var.ami
  instance_type          = "t3.micro"
  vpc_security_group_ids = [var.app_sg]

  iam_instance_profile {
    name = aws_iam_instance_profile.app.name
  }
  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }
  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_type           = "gp3"
      volume_size           = 10
      encrypted             = true
      delete_on_termination = true
    }
  }
  # 起動時に S3 から JAR を取得し、SHA-256 が一致したらアプリを起動する。
  user_data = base64encode(templatefile("${path.module}/boot.sh.tftpl", {
    region   = var.region
    digest   = var.digest
    releases = var.releases
    secret   = var.secret
    host     = var.db_host
    logs     = aws_cloudwatch_log_group.app.name
  }))
}

# --- Auto Scaling ---

# ALB のヘルスチェック結果をもとに、異常な EC2 を自動で入れ替える。
resource "aws_autoscaling_group" "app" {
  name                      = var.name
  min_size                  = var.capacity
  desired_capacity          = var.capacity
  max_size                  = var.capacity * 2
  vpc_zone_identifier       = var.private_ids
  target_group_arns         = [aws_lb_target_group.app.arn]
  health_check_type         = "ELB"
  health_check_grace_period = 420
  min_elb_capacity          = var.capacity
  wait_for_capacity_timeout = "15m"

  launch_template {
    id      = aws_launch_template.app.id
    version = tostring(aws_launch_template.app.latest_version)
  }
  # 更新中も希望台数を維持できるよう、新しい EC2 を先に起動する。
  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = 100
      max_healthy_percentage = 200
      instance_warmup        = 90
      auto_rollback          = true
    }
  }
  tag {
    key                 = "Name"
    value               = var.name
    propagate_at_launch = true
  }
  depends_on = [aws_lb_listener.app, aws_iam_role_policy.app]
}

output "alb_arn" {
  value      = aws_lb.app.arn
  depends_on = [aws_lb_listener.app]
}
output "alb_dns" { value = aws_lb.app.dns_name }
output "lb_suffix" { value = aws_lb.app.arn_suffix }
output "tg_suffix" { value = aws_lb_target_group.app.arn_suffix }
output "tg_arn" { value = aws_lb_target_group.app.arn }
output "asg_name" { value = aws_autoscaling_group.app.name }
output "log_group" { value = aws_cloudwatch_log_group.app.name }
