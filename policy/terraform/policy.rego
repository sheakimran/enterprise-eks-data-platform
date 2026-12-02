package terraform

import future.keywords.contains
import future.keywords.if
import future.keywords.in

# Every PostgreSQL instance, including replicas, must be encrypted and private.
deny contains msg if {
  some path, value in walk(input)
  is_object(value)
  object.get(value, "engine", "") == "postgres"
  object.get(value, "storage_encrypted", false) != true
  msg := sprintf("RDS instance at %v must set storage_encrypted = true", [path])
}

deny contains msg if {
  some path, value in walk(input)
  is_object(value)
  object.get(value, "engine", "") == "postgres"
  object.get(value, "publicly_accessible", false) == true
  msg := sprintf("RDS instance at %v must not be publicly accessible", [path])
}

# Security groups must not expose ingress to the whole internet.
deny contains msg if {
  some path, value in walk(input)
  is_object(value)
  some rule in object.get(value, "ingress", [])
  some cidr in object.get(rule, "cidr_blocks", [])
  cidr == "0.0.0.0/0"
  msg := sprintf("Security group ingress at %v allows 0.0.0.0/0", [path])
}
