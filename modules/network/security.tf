resource "aws_security_group" "service" {
  for_each    = toset(["alb", "app", "db", "init"])
  name_prefix = "${var.name}-${each.key}-"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${var.name}-${each.key}" }
}

# CloudFront's origin-facing managed prefix list. The load balancer is internal.
resource "aws_vpc_security_group_ingress_rule" "cloudfront" {
  security_group_id = aws_security_group.service["alb"].id
  prefix_list_id    = var.cloudfront_prefix_id
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
}

locals {
  connections = {
    http     = { src = "alb", dst = "app", port = 8080 }
    mysql    = { src = "app", dst = "db", port = 3306 }
    db_setup = { src = "init", dst = "db", port = 3306 }
  }
}

# Each new connection needs both a source egress rule and a destination ingress rule.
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

resource "aws_vpc_security_group_egress_rule" "https" {
  for_each          = toset(["app", "init"])
  security_group_id = aws_security_group.service[each.key].id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}
