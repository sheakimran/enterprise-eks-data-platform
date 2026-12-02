data "aws_region" "current" {}
data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

locals {
  tags = merge(var.tags, {
    Project     = var.project
    Environment = var.environment
    Database    = var.name
    ManagedBy   = "terraform"
  })
  secret_name = "${var.project}/${var.environment}/${var.name}"
}

resource "random_password" "master" {
  length           = 32
  special          = true
  override_special = "!#$%&*()-_=+[]{}?"
}

resource "aws_kms_key" "this" {
  description             = "${var.name} ${var.environment} RDS encryption"
  deletion_window_in_days = 30
  enable_key_rotation     = true
  tags                    = local.tags
}

resource "aws_kms_alias" "this" {
  name          = "alias/${var.project}-${var.environment}-${var.name}-rds"
  target_key_id = aws_kms_key.this.key_id
}

resource "aws_db_subnet_group" "this" {
  name       = "${var.project}-${var.environment}-${var.name}"
  subnet_ids = var.subnet_ids
  tags       = local.tags
}

resource "aws_security_group" "this" {
  name        = "${var.project}-${var.environment}-${var.name}-rds"
  description = "Private PostgreSQL access for ${var.name}"
  vpc_id      = var.vpc_id
  egress      = []
  tags        = merge(local.tags, { Name = "${var.project}-${var.environment}-${var.name}-rds" })
}

resource "aws_vpc_security_group_ingress_rule" "postgres" {
  for_each = toset(var.allowed_security_group_ids)

  security_group_id            = aws_security_group.this.id
  referenced_security_group_id = each.value
  from_port                    = 5432
  to_port                      = 5432
  ip_protocol                  = "tcp"
  description                  = "PostgreSQL from approved application or bastion security group"
}

resource "aws_db_parameter_group" "this" {
  name   = "${var.project}-${var.environment}-${var.name}-pg16"
  family = "postgres16"

  parameter {
    name  = "rds.force_ssl"
    value = "1"
  }

  tags = local.tags
}

resource "aws_iam_role" "rds_monitoring" {
  name = "${var.project}-${var.environment}-${var.name}-rds-monitoring"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "monitoring.rds.${data.aws_partition.current.dns_suffix}" }
      Action    = "sts:AssumeRole"
    }]
  })
  tags = local.tags
}

resource "aws_iam_role_policy_attachment" "rds_monitoring" {
  role       = aws_iam_role.rds_monitoring.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
}

resource "aws_db_instance" "primary" {
  identifier                      = "${var.project}-${var.environment}-${var.name}"
  engine                          = "postgres"
  engine_version                  = var.engine_version
  instance_class                  = var.instance_class
  allocated_storage               = var.allocated_storage
  max_allocated_storage           = var.max_allocated_storage
  storage_type                    = "gp3"
  storage_encrypted               = true
  kms_key_id                      = aws_kms_key.this.arn
  db_name                         = replace(var.name, "-", "_")
  username                        = "app_admin"
  password                        = random_password.master.result
  port                            = 5432
  db_subnet_group_name            = aws_db_subnet_group.this.name
  vpc_security_group_ids          = [aws_security_group.this.id]
  parameter_group_name            = aws_db_parameter_group.this.name
  publicly_accessible             = false
  multi_az                        = var.multi_az
  backup_retention_period         = var.backup_retention_days
  backup_window                   = "03:00-04:00"
  maintenance_window              = "sun:04:00-sun:05:00"
  auto_minor_version_upgrade      = false
  allow_major_version_upgrade     = false
  apply_immediately               = false
  copy_tags_to_snapshot           = true
  deletion_protection             = var.deletion_protection
  delete_automated_backups        = !var.deletion_protection
  skip_final_snapshot             = !var.deletion_protection
  final_snapshot_identifier       = var.deletion_protection ? "${var.project}-${var.environment}-${var.name}-final" : null
  performance_insights_enabled    = true
  performance_insights_kms_key_id = aws_kms_key.this.arn
  enabled_cloudwatch_logs_exports = ["postgresql", "upgrade"]
  monitoring_interval             = 60
  monitoring_role_arn             = aws_iam_role.rds_monitoring.arn
  tags                            = merge(local.tags, { Name = "${var.project}-${var.environment}-${var.name}" })

  lifecycle {
    ignore_changes = [password]
  }
}

resource "aws_secretsmanager_secret" "writer" {
  name                    = local.secret_name
  description             = "${var.name} PostgreSQL writer credentials"
  kms_key_id              = aws_kms_key.this.arn
  recovery_window_in_days = var.deletion_protection ? 30 : 0
  tags                    = local.tags
}

resource "aws_secretsmanager_secret_version" "writer" {
  secret_id = aws_secretsmanager_secret.writer.id
  secret_string = jsonencode({
    host     = aws_db_instance.primary.address
    port     = aws_db_instance.primary.port
    username = aws_db_instance.primary.username
    password = random_password.master.result
    dbname   = aws_db_instance.primary.db_name
    engine   = "postgres"
    role     = "writer"
  })
}

resource "aws_db_instance" "replica" {
  count = var.create_read_replica ? 1 : 0

  identifier                      = "${var.project}-${var.environment}-${var.name}-replica"
  replicate_source_db             = aws_db_instance.primary.identifier
  instance_class                  = var.replica_instance_class
  storage_encrypted               = true
  kms_key_id                      = aws_kms_key.this.arn
  publicly_accessible             = false
  vpc_security_group_ids          = [aws_security_group.this.id]
  parameter_group_name            = aws_db_parameter_group.this.name
  backup_retention_period         = 0
  auto_minor_version_upgrade      = false
  apply_immediately               = false
  deletion_protection             = var.deletion_protection
  skip_final_snapshot             = true
  performance_insights_enabled    = true
  performance_insights_kms_key_id = aws_kms_key.this.arn
  tags                            = merge(local.tags, { Name = "${var.project}-${var.environment}-${var.name}-replica" })
}

resource "aws_secretsmanager_secret" "reader" {
  count = var.create_read_replica ? 1 : 0

  name                    = "${local.secret_name}-read"
  description             = "${var.name} PostgreSQL read-only credentials"
  kms_key_id              = aws_kms_key.this.arn
  recovery_window_in_days = var.deletion_protection ? 30 : 0
  tags                    = local.tags
}

resource "aws_secretsmanager_secret_version" "reader" {
  count = var.create_read_replica ? 1 : 0

  secret_id = aws_secretsmanager_secret.reader[0].id
  secret_string = jsonencode({
    host     = aws_db_instance.replica[0].address
    port     = aws_db_instance.replica[0].port
    username = aws_db_instance.primary.username
    password = random_password.master.result
    dbname   = aws_db_instance.primary.db_name
    engine   = "postgres"
    role     = "reader"
  })
}