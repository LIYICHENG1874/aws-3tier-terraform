# ここで入力値を定義し、main.tf で各モジュールに渡す。実行例は docs/lab.md を参照。
variable "region" {
  type    = string
  default = "ap-northeast-1"
}

# ここでは 12 桁の形式を確認し、実際の接続先との一致は provider.tf で確認する。
variable "account_id" {
  description = "12 digit sandbox account ID. Must match the current caller."
  type        = string
  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "Use a 12 digit AWS account ID."
  }
}

# network でプレフィックスを 8 ビット延ばして /24 を切り出すため、VPC は /16 に限定する。
variable "vpc_cidr" {
  type    = string
  default = "10.0.0.0/16"
  validation {
    condition     = can(cidrnetmask(var.vpc_cidr)) && endswith(var.vpc_cidr, "/16")
    error_message = "Use an IPv4 /16 for the six /24 subnets."
  }
}

# 通常は 1 台、交換時の影響を比べるときは 2 台にする。監視のしきい値にも同じ値を使う。
variable "capacity" {
  description = "Use 1 for basic tests or 2 for the recovery exercise."
  type        = number
  default     = 1
  validation {
    condition     = contains([1, 2], var.capacity)
    error_message = "Lab capacity must be 1 or 2."
  }
}

# 同じ SHA-256 を S3 のオブジェクト名、EC2 起動時の照合、デプロイ後の確認に使う。
variable "jar_sha256" {
  description = "Content address of a JAR uploaded to the private releases bucket."
  type        = string
  validation {
    condition     = can(regex("^[a-f0-9]{64}$", var.jar_sha256))
    error_message = "Expected a lowercase SHA-256 digest."
  }
}

# 未指定なら main.tf で最新の AMI を検索する。同じ OS イメージで再検証するときは ID を指定する。
variable "ami_id" {
  description = "Optional pinned x86_64 Amazon Linux 2023 AMI."
  type        = string
  default     = null
}
