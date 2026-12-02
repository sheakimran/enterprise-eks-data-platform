variable "project" { type = string }
variable "environment" { type = string }
variable "cluster_name" { type = string }
variable "cluster_endpoint" { type = string }
variable "oidc_provider_arn" { type = string }
variable "oidc_issuer" { type = string }
variable "region" { type = string }
variable "account_id" { type = string }
variable "tags" {
  type    = map(string)
  default = {}
}
