variable "region" {
  type    = string
  default = "ap-northeast-1"
}

variable "account_id" {
  description = "12 digit sandbox account ID. Must match the current caller."
  type        = string
  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "Use a 12 digit AWS account ID."
  }
}

variable "vpc_cidr" {
  type    = string
  default = "10.0.0.0/16"
  validation {
    condition     = can(cidrnetmask(var.vpc_cidr)) && endswith(var.vpc_cidr, "/16")
    error_message = "Use an IPv4 /16 for the six /24 subnets."
  }
}

variable "capacity" {
  description = "Use 1 for basic tests or 2 for the recovery exercise."
  type        = number
  default     = 1
  validation {
    condition     = contains([1, 2], var.capacity)
    error_message = "Lab capacity must be 1 or 2."
  }
}

variable "jar_sha256" {
  description = "Content address of a JAR uploaded to the private releases bucket."
  type        = string
  validation {
    condition     = can(regex("^[a-f0-9]{64}$", var.jar_sha256))
    error_message = "Expected a lowercase SHA-256 digest."
  }
}

variable "ami_id" {
  description = "Optional pinned x86_64 Amazon Linux 2023 AMI."
  type        = string
  default     = null
}
