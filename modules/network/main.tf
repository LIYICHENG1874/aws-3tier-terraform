# VPC 内の通信経路を用途別に分ける。接続先とポートの制御は security.tf で行う。

variable "name" { type = string }
variable "cidr" { type = string }
variable "azs" { type = list(string) }
variable "cloudfront_prefix_id" { type = string }

# --- VPC ---

# RDS のエンドポイントの名前解決に VPC の DNS を使う。
resource "aws_vpc" "main" {
  cidr_block           = var.cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = var.name }
}

# --- サブネット ---

locals {
  # /16 を /24 に分割する。例えば 10.0.0.0/16 の場合、db-b は 10.0.22.0/24 になる。
  subnets = {
    public-a  = { layer = "public", az = var.azs[0], cidr = cidrsubnet(var.cidr, 8, 1) }
    public-b  = { layer = "public", az = var.azs[1], cidr = cidrsubnet(var.cidr, 8, 2) }
    private-a = { layer = "private", az = var.azs[0], cidr = cidrsubnet(var.cidr, 8, 11) }
    private-b = { layer = "private", az = var.azs[1], cidr = cidrsubnet(var.cidr, 8, 12) }
    db-a      = { layer = "db", az = var.azs[0], cidr = cidrsubnet(var.cidr, 8, 21) }
    db-b      = { layer = "db", az = var.azs[1], cidr = cidrsubnet(var.cidr, 8, 22) }
  }
}

resource "aws_subnet" "tier" {
  for_each                = local.subnets
  vpc_id                  = aws_vpc.main.id
  availability_zone       = each.value.az
  cidr_block              = each.value.cidr
  map_public_ip_on_launch = false
  tags                    = { Name = "${var.name}-${each.key}" }
}

# --- Internet Gateway・NAT Gateway ---

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id
}

resource "aws_eip" "nat" {
  domain = "vpc"
}

# EC2 と Lambda から外部への通信に使う。検証費用を抑えるため、両 AZ で 1 台を共有する。
resource "aws_nat_gateway" "main" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.tier["public-a"].id
  depends_on    = [aws_internet_gateway.main]
}

# --- ルートテーブル ---

# 同じ用途のサブネットでルートテーブルを共有する。DB 用にはデフォルトルートを設けない。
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

# public からインターネットへの通信はインターネットゲートウェイに送る。
resource "aws_route" "internet" {
  route_table_id         = aws_route_table.tier["public"].id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.main.id
}

# private の EC2 は NAT ゲートウェイ経由でパッケージなどを取得する。
resource "aws_route" "outbound" {
  route_table_id         = aws_route_table.tier["private"].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.main.id
}

output "vpc_id" { value = aws_vpc.main.id }
# EC2 の起動や DB の初期化に必要な経路とセキュリティグループのルールがそろうまで待つ。
output "private_ids" {
  value = [aws_subnet.tier["private-a"].id, aws_subnet.tier["private-b"].id]
  depends_on = [
    aws_route_table_association.tier, aws_route.internet, aws_route.outbound,
    aws_vpc_security_group_ingress_rule.internal, aws_vpc_security_group_egress_rule.internal,
    aws_vpc_security_group_egress_rule.https, aws_vpc_security_group_ingress_rule.cloudfront
  ]
}
output "db_ids" {
  value = [aws_subnet.tier["db-a"].id, aws_subnet.tier["db-b"].id]
}
output "sg" { value = { for k, group in aws_security_group.service : k => group.id } }
