variable "name" { type = string }
variable "cidr" { type = string }
variable "azs" { type = list(string) }
variable "cloudfront_prefix_id" { type = string }

resource "aws_vpc" "main" {
  cidr_block           = var.cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = var.name }
}

locals {
  # Keep the original /24 layout. Keys stay stable when AZ data is unknown during plan.
  slots = { a = 0, b = 1 }
  subnets = merge([for layer, offset in { public = 1, private = 11, db = 21 } : {
    for slot, i in local.slots : "${layer}-${slot}" => {
      layer = layer
      az    = var.azs[i]
      cidr  = cidrsubnet(var.cidr, 8, offset + i)
    }
  }]...)
}

resource "aws_subnet" "tier" {
  for_each                = local.subnets
  vpc_id                  = aws_vpc.main.id
  availability_zone       = each.value.az
  cidr_block              = each.value.cidr
  map_public_ip_on_launch = false
  tags                    = { Name = "${var.name}-${each.key}" }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id
}

resource "aws_eip" "nat" {
  domain = "vpc"
}

resource "aws_nat_gateway" "main" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.tier["public-a"].id
  depends_on    = [aws_internet_gateway.main]
}

resource "aws_route_table" "tier" {
  for_each = toset(["public", "private", "db"])
  vpc_id   = aws_vpc.main.id
  tags     = { Name = "${var.name}-${each.key}" }
}

resource "aws_route_table_association" "tier" {
  for_each       = local.subnets
  subnet_id      = aws_subnet.tier[each.key].id
  route_table_id = aws_route_table.tier[each.value.layer].id
}

resource "aws_route" "internet" {
  route_table_id         = aws_route_table.tier["public"].id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.main.id
}

resource "aws_route" "outbound" {
  route_table_id         = aws_route_table.tier["private"].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.main.id
}

output "vpc_id" { value = aws_vpc.main.id }
output "private_ids" {
  value = [for slot in keys(local.slots) : aws_subnet.tier["private-${slot}"].id]
  depends_on = [
    aws_route_table_association.tier, aws_route.internet, aws_route.outbound,
    aws_vpc_security_group_ingress_rule.internal, aws_vpc_security_group_egress_rule.internal,
    aws_vpc_security_group_egress_rule.https, aws_vpc_security_group_ingress_rule.cloudfront
  ]
}
output "db_ids" {
  value = [for slot in keys(local.slots) : aws_subnet.tier["db-${slot}"].id]
}
output "sg" { value = { for k, group in aws_security_group.service : k => group.id } }
