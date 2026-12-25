# OpsDesk の 5 つのモジュールをつなぎ、サブネット ID や DB の接続先を受け渡す。

locals {
  name     = "opsdesk-lab"
  releases = "opsdesk-releases-${var.account_id}-${var.region}"
}

data "aws_availability_zones" "standard" {
  state = "available"
  filter {
    name   = "zone-type"
    values = ["availability-zone"]
  }
}

data "aws_ec2_managed_prefix_list" "cloudfront" {
  name = "com.amazonaws.global.cloudfront.origin-facing"
}

# AMI を指定しない場合は、条件に合う最新の Amazon Linux 2023 を使う。
data "aws_ami" "al2023" {
  count       = var.ami_id == null ? 1 : 0
  most_recent = true
  owners      = ["amazon"]
  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-kernel-*-x86_64"]
  }
}

# 2 つの AZ に public、private、DB 用のサブネットを 1 つずつ用意する。
module "network" {
  source               = "./modules/network"
  name                 = local.name
  cidr                 = var.vpc_cidr
  azs                  = slice(sort(data.aws_availability_zones.standard.names), 0, 2)
  cloudfront_prefix_id = data.aws_ec2_managed_prefix_list.cloudfront.id
}

# RDS は DB 用サブネットに、初期化用 Lambda は EC2 と同じ private サブネットに置く。
module "database" {
  source      = "./modules/database"
  name        = local.name
  db_ids      = module.network.db_ids
  private_ids = module.network.private_ids
  db_sg       = module.network.sg["db"]
  init_sg     = module.network.sg["init"]
  bundle      = "${path.root}/.build/init.zip"
}

# EC2 に DB の接続先とシークレットの ARN を渡し、パスワードはアプリの起動時に取得する。
module "application" {
  source      = "./modules/application"
  name        = local.name
  region      = var.region
  ami         = var.ami_id != null ? var.ami_id : data.aws_ami.al2023[0].id
  capacity    = var.capacity
  private_ids = module.network.private_ids
  vpc_id      = module.network.vpc_id
  app_sg      = module.network.sg["app"]
  alb_sg      = module.network.sg["alb"]
  releases    = local.releases
  digest      = var.jar_sha256
  secret      = module.database.secret_arn
  db_host     = module.database.host
}

# CloudFront を共通の入口にして、画面と API を同じドメインで提供する。
module "edge" {
  source   = "./modules/edge"
  name     = local.name
  frontend = "${path.root}/frontend"
  alb_arn  = module.application.alb_arn
  alb_dns  = module.application.alb_dns
}

# EC2 の希望台数を、正常なターゲット数を監視するアラームのしきい値にも使う。
module "monitoring" {
  source    = "./modules/monitoring"
  name      = local.name
  capacity  = var.capacity
  lb_suffix = module.application.lb_suffix
  tg_suffix = module.application.tg_suffix
}
