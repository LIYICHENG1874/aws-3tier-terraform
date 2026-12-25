# 内部 ALB、EC2、RDS、初期化用 Lambda ごとにセキュリティグループを分ける。

resource "aws_security_group" "service" {
  for_each    = toset(["alb", "app", "db", "init"])
  name_prefix = "${var.name}-${each.key}-"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${var.name}-${each.key}" }
}

# 内部 ALB の 80 番ポートには、CloudFront の接続元 IP をまとめたプレフィックスリストを使う。
resource "aws_vpc_security_group_ingress_rule" "cloudfront" {
  security_group_id = aws_security_group.service["alb"].id
  prefix_list_id    = var.cloudfront_prefix_id
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
}

# 設定漏れを防ぐため、接続元の送信ルールと接続先の受信ルールを同じ一覧から作る。
locals {
  connections = {
    http     = { src = "alb", dst = "app", port = 8080 }
    mysql    = { src = "app", dst = "db", port = 3306 }
    db_setup = { src = "init", dst = "db", port = 3306 }
  }
}

resource "aws_vpc_security_group_egress_rule" "internal" {
  for_each                     = local.connections
  security_group_id            = aws_security_group.service[each.value.src].id
  referenced_security_group_id = aws_security_group.service[each.value.dst].id
  ip_protocol                  = "tcp"
  from_port                    = each.value.port
  to_port                      = each.value.port
}

resource "aws_vpc_security_group_ingress_rule" "internal" {
  for_each                     = local.connections
  security_group_id            = aws_security_group.service[each.value.dst].id
  referenced_security_group_id = aws_security_group.service[each.value.src].id
  ip_protocol                  = "tcp"
  from_port                    = each.value.port
  to_port                      = each.value.port
}

# Secrets Manager などに接続するため、EC2 と Lambda から外部への HTTPS 通信を許可する。
resource "aws_vpc_security_group_egress_rule" "https" {
  for_each          = toset(["app", "init"])
  security_group_id = aws_security_group.service[each.key].id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}
