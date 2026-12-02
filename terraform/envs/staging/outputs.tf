output "cluster_name" { value = module.eks.cluster_name }
output "cluster_endpoint" { value = module.eks.cluster_endpoint }
output "cluster_certificate_authority_data" { value = module.eks.cluster_certificate_authority_data }
output "region" { value = var.region }
output "vpc_id" { value = module.network.vpc_id }
output "private_subnet_ids" { value = module.network.private_subnet_ids }
output "database_subnet_ids" { value = module.network.database_subnet_ids }
output "eks_bastion_instance_id" { value = module.bastion.eks_instance_id }
output "db_bastion_instance_id" { value = module.bastion.db_instance_id }
output "external_secrets_role_arn" { value = module.eks.external_secrets_role_arn }
output "cert_manager_role_arn" { value = module.eks.cert_manager_role_arn }
output "karpenter_controller_role_arn" { value = module.karpenter.controller_role_arn }
output "karpenter_node_role_arn" { value = module.karpenter.node_role_arn }
output "karpenter_interruption_queue_name" { value = module.karpenter.interruption_queue_name }
output "databases" {
  value = {
    orders = {
      writer_endpoint = module.orders_db.endpoint
      reader_endpoint = module.orders_db.read_replica_endpoint
      writer_secret   = module.orders_db.writer_secret_name
      reader_secret   = module.orders_db.reader_secret_name
    }
    payments = {
      writer_endpoint = module.payments_db.endpoint
      reader_endpoint = module.payments_db.read_replica_endpoint
      writer_secret   = module.payments_db.writer_secret_name
      reader_secret   = module.payments_db.reader_secret_name
    }
    inventory = {
      writer_endpoint = module.inventory_db.endpoint
      reader_endpoint = module.inventory_db.read_replica_endpoint
      writer_secret   = module.inventory_db.writer_secret_name
      reader_secret   = module.inventory_db.reader_secret_name
    }
    analytics = var.enable_analytics ? {
      writer_endpoint = module.analytics_db[0].endpoint
      reader_endpoint = module.analytics_db[0].read_replica_endpoint
      writer_secret   = module.analytics_db[0].writer_secret_name
      reader_secret   = module.analytics_db[0].reader_secret_name
    } : null
  }
}
output "grafana_secret_name" { value = aws_secretsmanager_secret.grafana.name }
output "redis_secret_name" { value = aws_secretsmanager_secret.redis.name }
output "account_id" { value = data.aws_caller_identity.current.account_id }
