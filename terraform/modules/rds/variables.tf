variable "project" { type = string }
variable "environment" { type = string }
variable "name" { type = string }
variable "vpc_id" { type = string }
variable "subnet_ids" { type = list(string) }
variable "allowed_security_group_ids" { type = list(string) }
variable "instance_class" { type = string }
variable "replica_instance_class" { type = string }
variable "allocated_storage" { type = number }
variable "max_allocated_storage" { type = number }
variable "multi_az" { type = bool }
variable "create_read_replica" { type = bool }
variable "deletion_protection" { type = bool }
variable "backup_retention_days" { type = number }
variable "engine_version" {
  type    = string
  default = "16.4"
}
variable "tags" {
  type    = map(string)
  default = {}
}
