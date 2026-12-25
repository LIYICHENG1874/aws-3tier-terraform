# ALB のメトリクスを監視し、異常時と復旧時に SNS へ通知する。

variable "name" { type = string }
variable "lb_suffix" { type = string }
variable "tg_suffix" { type = string }
variable "capacity" { type = number }

# メールで受け取る場合は、別途このトピックへの購読登録と承認が必要になる。
resource "aws_sns_topic" "alerts" {
  name = "${var.name}-alerts"
}

# 正常な EC2 の台数不足、異常な EC2 の発生、アプリが返す 5xx エラーを別々に監視する。
# 台数不足は 2 分続いたら通知する。このアラームだけは欠損データも異常として扱う。
resource "aws_cloudwatch_metric_alarm" "targets" {
  for_each = {
    capacity  = { metric = "HealthyHostCount", stat = "Minimum", op = "LessThanThreshold", limit = var.capacity }
    unhealthy = { metric = "UnHealthyHostCount", stat = "Maximum", op = "GreaterThanThreshold", limit = 0 }
    http5xx   = { metric = "HTTPCode_Target_5XX_Count", stat = "Sum", op = "GreaterThanOrEqualToThreshold", limit = 3 }
  }
  alarm_name          = "${var.name}-${each.key}"
  namespace           = "AWS/ApplicationELB"
  metric_name         = each.value.metric
  dimensions          = { LoadBalancer = var.lb_suffix, TargetGroup = var.tg_suffix }
  statistic           = each.value.stat
  comparison_operator = each.value.op
  threshold           = each.value.limit
  period              = 60
  evaluation_periods  = each.key == "capacity" ? 2 : 1
  treat_missing_data  = each.key == "capacity" ? "breaching" : "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

output "topic" { value = aws_sns_topic.alerts.arn }
