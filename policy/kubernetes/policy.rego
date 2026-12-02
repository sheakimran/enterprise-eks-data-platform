package kubernetes

import future.keywords.contains
import future.keywords.if
import future.keywords.in

# Every container must run as non-root with an immutable root filesystem.
deny contains msg if {
  some doc in input
  doc.kind == "Deployment"
  some container in doc.spec.template.spec.containers
  not container.securityContext.runAsNonRoot
  msg := sprintf("Deployment/%s container %s must set runAsNonRoot=true", [doc.metadata.name, container.name])
}

deny contains msg if {
  some doc in input
  doc.kind == "Deployment"
  some container in doc.spec.template.spec.containers
  not container.securityContext.readOnlyRootFilesystem
  msg := sprintf("Deployment/%s container %s must set readOnlyRootFilesystem=true", [doc.metadata.name, container.name])
}

deny contains msg if {
  some doc in input
  doc.kind == "Deployment"
  some container in doc.spec.template.spec.containers
  not container.resources.limits.memory
  msg := sprintf("Deployment/%s container %s must set a memory limit", [doc.metadata.name, container.name])
}

# No :latest images anywhere.
deny contains msg if {
  some doc in input
  doc.kind == "Deployment"
  some container in doc.spec.template.spec.containers
  endswith(container.image, ":latest")
  msg := sprintf("Deployment/%s uses image %s with the :latest tag", [doc.metadata.name, container.image])
}

# Workload namespaces must not allow host namespaces.
deny contains msg if {
  some doc in input
  doc.kind == "Pod"
  doc.spec.hostNetwork
  msg := sprintf("Pod %s uses hostNetwork", [doc.metadata.name])
}
