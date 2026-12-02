variable "project" { type = string }
variable "environment" { type = string }
variable "cluster_name" { type = string }
variable "cluster_version" { type = string }
variable "vpc_id" { type = string }
variable "vpc_cidr" { type = string }
variable "private_subnet_ids" { type = list(string) }
variable "endpoint_public_access" { type = bool }
variable "public_access_cidrs" { type = list(string) }
variable "system_instance_types" { type = list(string) }
variable "system_desired_size" { type = number }
variable "system_min_size" { type = number }
variable "system_max_size" { type = number }
variable "service_ipv4_cidr" {
  type    = string
  default = "10.100.0.0/16"
}
variable "tags" {
  type    = map(string)
  default = {}
}
