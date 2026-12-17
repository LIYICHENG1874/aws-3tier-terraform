output "portal_url" { value = module.edge.url }
output "runtime_secret_arn" { value = module.database.secret_arn }
output "asg_name" { value = module.application.asg_name }
output "target_group_arn" { value = module.application.tg_arn }
output "log_group" { value = module.application.log_group }
output "alarm_topic_arn" { value = module.monitoring.topic }
output "release_sha256" { value = var.jar_sha256 }
