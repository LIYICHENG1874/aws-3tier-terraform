mock_provider "aws" {}

variables {
  name                 = "test"
  cidr                 = "10.88.0.0/16"
  azs                  = ["ap-northeast-1a", "ap-northeast-1c"]
  cloudfront_prefix_id = "pl-12345678"
}

run "private_database" {
  command = apply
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
