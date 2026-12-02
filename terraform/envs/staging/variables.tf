variable "project" {
  type    = string
  default = "eks-istio-data-platform"
}

variable "environment" {
  type        = string
  description = "test, staging, or prod"
  validation {
    condition     = contains(["test", "staging", "prod"], var.environment)
    error_message = "environment must be test, staging, or prod."
  }
}

variable "region" { type = string }
variable "vpc_cidr" { type = string }
variable "cluster_version" { type = string }
variable "admin_cidr" { type = string }
variable "endpoint_public_access" { type = bool }
variable "system_instance_types" { type = list(string) }
variable "system_desired_size" { type = number }
variable "system_min_size" { type = number }
variable "system_max_size" { type = number }
variable "db_instance_class" { type = string }
variable "db_replica_instance_class" { type = string }
variable "analytics_instance_class" { type = string }
variable "db_allocated_storage" { type = number }
variable "db_max_allocated_storage" { type = number }
variable "create_db_replicas" { type = bool }
variable "enable_analytics" { type = bool }
variable "deletion_protection" { type = bool }
variable "multi_az" { type = bool }
variable "backup_retention_days" { type = number }
variable "bastion_instance_type" { type = string }
variable "tags" {
  type    = map(string)
  default = {}
}
