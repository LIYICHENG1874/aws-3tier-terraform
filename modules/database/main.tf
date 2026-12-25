# 依頼と対応履歴を保存する RDS for MySQL を用意し、Lambda で初期化する。

variable "name" { type = string }
variable "db_ids" { type = list(string) }
variable "private_ids" { type = list(string) }
variable "db_sg" { type = string }
variable "init_sg" { type = string }
variable "bundle" { type = string }

# --- RDS ---

# RDS の配置先を、外部へのデフォルトルートがない DB 用サブネットに限定する。
resource "aws_db_subnet_group" "db" {
  name       = var.name
  subnet_ids = var.db_ids
}

# 検証費用を抑えるため、RDS はシングル AZ で運用する。
# 自動バックアップは無効で、削除時にも最終スナップショットを残さない。
resource "aws_db_instance" "mysql" {
  identifier                  = var.name
  engine                      = "mysql"
  engine_version              = "8.4"
  instance_class              = "db.t4g.micro"
  allocated_storage           = 20
  storage_encrypted           = true
  db_name                     = "opsdesk"
  username                    = "dbadmin"
  manage_master_user_password = true
  db_subnet_group_name        = aws_db_subnet_group.db.name
  vpc_security_group_ids      = [var.db_sg]
  publicly_accessible         = false
  multi_az                    = false
  skip_final_snapshot         = true
  backup_retention_period     = 0
  copy_tags_to_snapshot       = true
}

# --- Secrets Manager ---

# Terraform では保存先だけを作る。パスワードと JWT 署名鍵は初回に Lambda が生成する。
resource "aws_secretsmanager_secret" "runtime" {
  name_prefix             = "${var.name}-runtime-"
  recovery_window_in_days = 0
}

locals {
  master = aws_db_instance.mysql.master_user_secret[0].secret_arn
}

# --- 初期化用LambdaのIAM ---

resource "aws_iam_role" "init" {
  name_prefix = "${var.name}-init-"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "lambda.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "vpc" {
  role       = aws_iam_role.init.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

# Lambda にはマスター認証情報の読み取りと、アプリ用シークレットの読み書きを許可する。
resource "aws_iam_role_policy" "secrets" {
  role = aws_iam_role.init.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = local.master
      },
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue", "secretsmanager:PutSecretValue"]
        Resource = aws_secretsmanager_secret.runtime.arn
      }
    ]
  })
}

# --- 初期化用Lambda ---

resource "aws_cloudwatch_log_group" "init" {
  name              = "/aws/lambda/${var.name}-init"
  retention_in_days = 7
}

# VPC 内から非公開の RDS に接続し、テーブルとアプリ用 DB ユーザーを作成する。
resource "aws_lambda_function" "init" {
  function_name = "${var.name}-init"
  role          = aws_iam_role.init.arn
  filename      = var.bundle
  runtime       = "python3.12"
  handler       = "initialize.handler"
  timeout       = 90
  memory_size   = 256

  source_code_hash = try(filebase64sha256(var.bundle), null)
  environment {
    variables = {
      DB_HOST = aws_db_instance.mysql.address
      MASTER  = local.master
      RUNTIME = aws_secretsmanager_secret.runtime.arn
    }
  }
  vpc_config {
    security_group_ids = [var.init_sg]
    subnet_ids         = var.private_ids
  }
  lifecycle {
    precondition {
      condition     = fileexists(var.bundle)
      error_message = "Prepare the database bootstrap with python3 scripts/package_db.py."
    }
  }
  depends_on = [aws_iam_role_policy.secrets, aws_iam_role_policy_attachment.vpc, aws_cloudwatch_log_group.init]
}

# 初期化用 ZIP の更新時や、DB またはアプリ用シークレットの再作成時にも実行する。
resource "aws_lambda_invocation" "init" {
  function_name = aws_lambda_function.init.function_name
  input         = jsonencode({ task = "initialize" })
  triggers = {
    schema  = aws_lambda_function.init.source_code_hash
    db      = aws_db_instance.mysql.resource_id
    runtime = aws_secretsmanager_secret.runtime.arn
  }
  lifecycle {
    postcondition {
      condition     = try(jsondecode(self.result).initialized, false)
      error_message = "Database setup failed. Check the initialization log before starting instances."
    }
  }
}

output "host" { value = aws_db_instance.mysql.address }
# DB の準備が整う前に EC2 が起動しないよう、初期化の成功を待ってから ARN を渡す。
output "secret_arn" {
  value      = aws_secretsmanager_secret.runtime.arn
  depends_on = [aws_lambda_invocation.init]
}
