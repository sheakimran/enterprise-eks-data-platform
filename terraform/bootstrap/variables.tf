variable "project" {
  type    = string
  default = "eks-istio-data-platform"
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "tags" {
  type    = map(string)
  default = { ManagedBy = "terraform" }
}
