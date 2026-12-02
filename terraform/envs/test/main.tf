locals {
  cluster_name = "${var.project}-${var.environment}"
  tags = merge(var.tags, {
    Environment = var.environment
    Project     = var.project
  })
}

module "network" {
  source = "../../modules/network"

  project              = var.project
  environment          = var.environment
  cluster_name         = local.cluster_name
  vpc_cidr             = var.vpc_cidr
  enable_vpc_endpoints = true
  tags                 = local.tags
}

module "eks" {
  source = "../../modules/eks"

  project                = var.project
  environment            = var.environment
  cluster_name           = local.cluster_name
  cluster_version        = var.cluster_version
  vpc_id                 = module.network.vpc_id
  vpc_cidr               = module.network.vpc_cidr
  private_subnet_ids     = module.network.private_subnet_ids
  endpoint_public_access = var.endpoint_public_access
  public_access_cidrs    = var.endpoint_public_access ? [var.admin_cidr] : []
  system_instance_types  = var.system_instance_types
  system_desired_size    = var.system_desired_size
  system_min_size        = var.system_min_size
  system_max_size        = var.system_max_size
  tags                   = local.tags
}

module "karpenter" {
  source = "../../modules/karpenter"

  project           = var.project
  environment       = var.environment
  cluster_name      = module.eks.cluster_name
  cluster_endpoint  = module.eks.cluster_endpoint
  oidc_provider_arn = module.eks.oidc_provider_arn
  oidc_issuer       = module.eks.oidc_issuer
  region            = var.region
  account_id        = data.aws_caller_identity.current.account_id
  tags              = local.tags
}

module "bastion" {
  source = "../../modules/bastion"

  project           = var.project
  environment       = var.environment
  cluster_name      = local.cluster_name
  vpc_id            = module.network.vpc_id
  public_subnet_ids = module.network.public_subnet_ids
  instance_type     = var.bastion_instance_type
  tags              = local.tags
}

resource "aws_eks_access_entry" "bastion" {
  cluster_name  = module.eks.cluster_name
  principal_arn = module.bastion.role_arn
  type          = "STANDARD"
  user_name     = "eks-bastion"
}

resource "aws_eks_access_policy_association" "bastion_admin" {
  cluster_name  = module.eks.cluster_name
  principal_arn = module.bastion.role_arn
  policy_arn    = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"

  access_scope { type = "cluster" }

  depends_on = [aws_eks_access_entry.bastion]
}

locals {
  db_security_group_ids = [
    module.eks.cluster_security_group_id,
    module.eks.node_security_group_id,
    module.bastion.security_group_id,
  ]
}

module "orders_db" {
  source = "../../modules/rds"

  project                    = var.project
  environment                = var.environment
  name                       = "orders"
  vpc_id                     = module.network.vpc_id
  subnet_ids                 = module.network.database_subnet_ids
  allowed_security_group_ids = local.db_security_group_ids
  instance_class             = var.db_instance_class
  replica_instance_class     = var.db_replica_instance_class
  allocated_storage          = var.db_allocated_storage
  max_allocated_storage      = var.db_max_allocated_storage
  multi_az                   = var.multi_az
  create_read_replica        = var.create_db_replicas
  deletion_protection        = var.deletion_protection
  backup_retention_days      = var.backup_retention_days
  tags                       = local.tags
}

module "payments_db" {
  source = "../../modules/rds"

  project                    = var.project
  environment                = var.environment
  name                       = "payments"
  vpc_id                     = module.network.vpc_id
  subnet_ids                 = module.network.database_subnet_ids
  allowed_security_group_ids = local.db_security_group_ids
  instance_class             = var.db_instance_class
  replica_instance_class     = var.db_replica_instance_class
  allocated_storage          = var.db_allocated_storage
  max_allocated_storage      = var.db_max_allocated_storage
  multi_az                   = var.multi_az
  create_read_replica        = var.create_db_replicas
  deletion_protection        = var.deletion_protection
  backup_retention_days      = var.backup_retention_days
  tags                       = local.tags
}

module "inventory_db" {
  source = "../../modules/rds"

  project                    = var.project
  environment                = var.environment
  name                       = "inventory"
  vpc_id                     = module.network.vpc_id
  subnet_ids                 = module.network.database_subnet_ids
  allowed_security_group_ids = local.db_security_group_ids
  instance_class             = var.db_instance_class
  replica_instance_class     = var.db_replica_instance_class
  allocated_storage          = var.db_allocated_storage
  max_allocated_storage      = var.db_max_allocated_storage
  multi_az                   = var.multi_az
  create_read_replica        = var.create_db_replicas
  deletion_protection        = var.deletion_protection
  backup_retention_days      = var.backup_retention_days
  tags                       = local.tags
}

module "analytics_db" {
  source = "../../modules/rds"
  count  = var.enable_analytics ? 1 : 0

  project                    = var.project
  environment                = var.environment
  name                       = "analytics"
  vpc_id                     = module.network.vpc_id
  subnet_ids                 = module.network.database_subnet_ids
  allowed_security_group_ids = local.db_security_group_ids
  instance_class             = var.analytics_instance_class
  replica_instance_class     = var.db_replica_instance_class
  allocated_storage          = var.db_allocated_storage
  max_allocated_storage      = var.db_max_allocated_storage
  multi_az                   = var.multi_az
  create_read_replica        = var.create_db_replicas
  deletion_protection        = var.deletion_protection
  backup_retention_days      = var.backup_retention_days
  tags                       = local.tags
}
# Bootstrap credentials consumed by External Secrets for Grafana and Redis.
resource "random_password" "grafana" {
  length  = 32
  special = false
}

resource "aws_secretsmanager_secret" "grafana" {
  name                    = "${var.project}/${var.environment}/grafana"
  description             = "Grafana admin credentials"
  recovery_window_in_days = var.deletion_protection ? 30 : 0
  tags                    = local.tags
}

resource "aws_secretsmanager_secret_version" "grafana" {
  secret_id     = aws_secretsmanager_secret.grafana.id
  secret_string = jsonencode({ admin_password = random_password.grafana.result })
}

resource "random_password" "redis" {
  length  = 32
  special = false
}

resource "aws_secretsmanager_secret" "redis" {
  name                    = "${var.project}/${var.environment}/redis"
  description             = "Redis AUTH password"
  recovery_window_in_days = var.deletion_protection ? 30 : 0
  tags                    = local.tags
}

resource "aws_secretsmanager_secret_version" "redis" {
  secret_id     = aws_secretsmanager_secret.redis.id
  secret_string = jsonencode({ password = random_password.redis.result })
}
