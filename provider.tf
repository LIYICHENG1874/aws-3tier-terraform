# Terraform 本体と AWS プロバイダーの対応バージョンを指定する。
terraform {
  required_version = ">= 1.11, < 2.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  # bootstrap が作ったバケット名とリージョンは scripts/lab.sh が init 時に渡す。
  # 同じ state を同時に更新しないよう、S3 のロックファイルを使う。
  backend "s3" {
    key          = "opsdesk/lab.tfstate"
    use_lockfile = true
    encrypt      = true
  }
}

# 操作先を検証用アカウントに限定し、対応するリソースに共通のタグを付ける。
provider "aws" {
  region              = var.region
  allowed_account_ids = [var.account_id]
  default_tags {
    tags = { Project = "opsdesk", Environment = "lab", ManagedBy = "Terraform" }
  }
}
