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

data "aws_ami" "al2023" {
  count       = var.ami_id == null ? 1 : 0
  most_recent = true
  owners      = ["amazon"]
  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-kernel-*-x86_64"]
  }
}

module "network" {
  source               = "./modules/network"
  name                 = local.name
  cidr                 = var.vpc_cidr
  azs                  = slice(sort(data.aws_availability_zones.standard.names), 0, 2)
  cloudfront_prefix_id = data.aws_ec2_managed_prefix_list.cloudfront.id
}

module "database" {
  source      = "./modules/database"
  name        = local.name
  db_ids      = module.network.db_ids
  private_ids = module.network.private_ids
  db_sg       = module.network.sg["db"]
  init_sg     = module.network.sg["init"]
  bundle      = "${path.root}/.build/init.zip"
}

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

module "edge" {
  source   = "./modules/edge"
  name     = local.name
  frontend = "${path.root}/frontend"
  alb_arn  = module.application.alb_arn
  alb_dns  = module.application.alb_dns
}

module "monitoring" {
  source    = "./modules/monitoring"
  name      = local.name
  capacity  = var.capacity
  lb_suffix = module.application.lb_suffix
  tg_suffix = module.application.tg_suffix
}
