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

run "single_instance" {
  command = plan
  assert {
    condition     = var.capacity == 1 && output.release_sha256 == var.jar_sha256
    error_message = "Default lab should start small and use the supplied release."
  }
}

run "two_instances" {
  command = plan
  variables {
    capacity = 2
    vpc_cidr = "10.12.0.0/16"
  }
}

run "reject_excess_capacity" {
  command = plan
  variables {
    capacity = 20
  }
  expect_failures = [var.capacity]
}
