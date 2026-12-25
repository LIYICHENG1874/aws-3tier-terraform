# AWS の応答を模擬する。ここでの apply は実際の VPC を作成しない。
mock_provider "aws" {}

variables {
  name                 = "test"
  cidr                 = "10.88.0.0/16"
  azs                  = ["ap-northeast-1a", "ap-northeast-1c"]
  cloudfront_prefix_id = "pl-12345678"
}

run "private_database" {
  command = apply
  # DB 用の 2 つのサブネットが専用ルートテーブルを使い、外向きの既定経路を持たないことを確認する。
  assert {
    condition = (
      length(aws_subnet.tier) == 6 &&
      aws_subnet.tier["db-b"].cidr_block == "10.88.22.0/24" &&
      aws_route.internet.route_table_id != aws_route_table.tier["db"].id &&
      aws_route.outbound.route_table_id != aws_route_table.tier["db"].id &&
      aws_route_table_association.tier["db-a"].route_table_id == aws_route_table.tier["db"].id &&
      aws_route_table_association.tier["db-b"].route_table_id == aws_route_table.tier["db"].id
    )
    error_message = "DB subnets must use the isolated table and the configured VPC range."
  }

  # EC2 から MySQL への接続には、EC2 側の送信と RDS 側の受信の両方で TCP 3306 の許可が必要。
  assert {
    condition = (
      aws_vpc_security_group_egress_rule.internal["mysql"].security_group_id == aws_security_group.service["app"].id &&
      aws_vpc_security_group_egress_rule.internal["mysql"].referenced_security_group_id == aws_security_group.service["db"].id &&
      aws_vpc_security_group_ingress_rule.internal["mysql"].security_group_id == aws_security_group.service["db"].id &&
      aws_vpc_security_group_ingress_rule.internal["mysql"].referenced_security_group_id == aws_security_group.service["app"].id &&
      alltrue([for rule in [aws_vpc_security_group_ingress_rule.internal["mysql"], aws_vpc_security_group_egress_rule.internal["mysql"]] :
        rule.ip_protocol == "tcp" && rule.from_port == 3306 && rule.to_port == 3306
      ])
    )
    error_message = "The app must be able to initiate MySQL connections to the DB group."
  }
}
