variable "project" { type = string }
variable "environment" { type = string }
variable "cluster_name" { type = string }
variable "vpc_cidr" { type = string }
variable "az_count" {
  type    = number
  default = 3
  validation {
    condition     = var.az_count >= 2 && var.az_count <= 4
    error_message = "az_count must be between 2 and 4."
  }
}
variable "enable_vpc_endpoints" {
  type    = bool
  default = true
}
variable "tags" {
  type    = map(string)
  default = {}
}
