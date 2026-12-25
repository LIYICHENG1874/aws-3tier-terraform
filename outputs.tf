# scripts/lab.sh はこの URL に /api/health を付けて、利用者と同じ入口から起動を確認する。
output "portal_url" { value = module.edge.url }

# 認証情報の取得先を示す ARN だけを出力する。パスワード自体は Secrets Manager に保存する。
output "runtime_secret_arn" { value = module.database.secret_arn }

# EC2 の入れ替え状況は ASG、通信を受け付けられる台数はターゲットグループで確認する。
output "asg_name" { value = module.application.asg_name }
output "target_group_arn" { value = module.application.tg_arn }

# 起動時の調査にはロググループ、アラームの購読には SNS トピックを使う。
output "log_group" { value = module.application.log_group }
output "alarm_topic_arn" { value = module.monitoring.topic }

# デプロイ対象の JAR を識別する値。実際に動いている版は API の応答で確認する。
output "release_sha256" { value = var.jar_sha256 }
