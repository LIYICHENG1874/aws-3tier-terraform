# AWS の代わりにモックを使い、常に同じ 2 つの AZ で構成を検証する。
mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = {
      names = ["ap-northeast-1a", "ap-northeast-1c"]
    }
  }
}

variables {
  account_id = "123456789012"
  ami_id     = "ami-0123456789abcdef0"
  jar_sha256 = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
}

# 既定の台数が 1 台で、指定した JAR のハッシュが出力に渡ることを確認する。
run "single_instance" {
  command = plan
  assert {
    condition     = var.capacity == 1 && output.release_sha256 == var.jar_sha256
    error_message = "Default lab should start small and use the supplied release."
  }
}

# 台数と VPC のアドレス範囲を変えても計画を作成できるか試す。
run "two_instances" {
  command = plan
  variables {
    capacity = 2
    vpc_cidr = "10.12.0.0/16"
  }
}

# 範囲外の台数が入力チェックで拒否されれば、このテストは成功する。
run "reject_excess_capacity" {
  command = plan
  variables {
    capacity = 20
  }
  expect_failures = [var.capacity]
}
