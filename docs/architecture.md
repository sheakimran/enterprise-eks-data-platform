# Architecture

## Goals

This platform answers a concrete question: how do you run a dozen small services on EKS with real isolation, private data, a mesh, autoscaling, and enough observability to operate it, without turning the repository into an unreadable pile of YAML?

Design goals:

- One Terraform code path, three environments, isolated state and CIDRs.
- No public database and no SSH. Human access goes through SSM.
- Git is the deployment interface. Argo CD reconciles both platform and applications.
- Every service gets the same security and traffic defaults from one Helm chart.
- Kafka, Redis and observability are separate namespaces so ownership and NetworkPolicy are explicit.
- Cost is visible through Kubecost and controlled by Karpenter, Spot for general workloads, and environment-specific database sizing.

Non-goals: this is not a multi-account AWS landing zone, a full commerce domain model, or a tuned production Kafka cluster. The [security](security.md) and [cost](cost.md) notes list the gaps.

## Account and network topology

Each environment is a separate Terraform root and state object. They can live in one AWS account for a demo, but production should use separate accounts. CIDRs do not overlap:

| Environment | VPC | Public | Private | Database |
|---|---|---|---|---|
| test | 10.10.0.0/16 | 10.10.0.0/20, .16.0/20, .32.0/20 | .48.0/20, .64.0/20, .80.0/20 | .96.0/20, .112.0/20, .128.0/20 |
| staging | 10.20.0.0/16 | same relative layout | same relative layout | same relative layout |
| prod | 10.30.0.0/16 | same relative layout | same relative layout | same relative layout |

There are three AZs. Each AZ has a public subnet with a NAT gateway, a private subnet for EKS nodes, and a database subnet with no route to the internet. The private route tables send `0.0.0.0/0` to the NAT in the same AZ. Database route tables have only the local route.

VPC endpoints for ECR, S3, STS, CloudWatch Logs, Secrets Manager, SSM and KMS reduce NAT data processing cost and keep AWS API traffic on the private network. Flow logs go to a KMS-encrypted CloudWatch log group.

Karpenter discovers subnets and security groups by the `karpenter.sh/discovery=<cluster-name>` tag. The node security group allows traffic from the cluster security group and the Karpenter node group. Database security groups reference those same groups plus the bastion group.

## EKS and Karpenter

- EKS control plane on 1.35, with API audit, authenticator, controller manager and scheduler logs.
- Secrets encrypted with a per-cluster KMS key.
- A small managed node group runs system components (CoreDNS, kube-proxy, VPC CNI, Karpenter, Argo CD, observability can land here or on Karpenter depending on scheduling).
- Karpenter runs two NodePools: `general` (Spot and on-demand, consolidation enabled) and `kafka` (on-demand, dedicated taint, minimal disruption).
- Karpenter interruption handling uses an SQS queue, EventBridge rules for Spot interruption, instance state change, rebalance recommendation, and a controller IAM role with the standard scoped policy.
- The Karpenter node role is granted `AmazonEKSWorkerNodePolicy`, ECR pull, and CNI permissions through the module.

Why Karpenter rather than only Cluster Autoscaler? Faster, bin-packed provisioning with instance-type flexibility and consolidation. The managed group remains for the components that should not depend on Karpenter being healthy.

## Istio request path

```text
client
  → Route 53 wildcard
  → AWS NLB (Istio ingress gateway service)
  → Istio Gateway (TLS termination, wildcard-tls)
  → VirtualService (host + retries + timeout)
  → service ClusterIP
  → Envoy sidecar
  → FastAPI container
```

Istio is installed in `istio-system` using the upstream base, istiod and gateway charts. The `apps` namespace has `istio-injection: enabled`; every service pod has a sidecar. `PeerAuthentication` sets mesh-wide STRICT mTLS. Each chart instance creates:

- `DestinationRule` with `ISTIO_MUTUAL` and outlier detection.
- `AuthorizationPolicy` that allows only `istio-system` and the app namespace.
- `VirtualService` for the public hostname.

Health probes are excluded from mesh interception by Istio defaults. The gateway uses a cert-manager `Certificate` for `*.example.com` per environment; DNS-01 is required because the wildcard is not validated by HTTP-01.

## Data layer

Each database is an independent RDS PostgreSQL instance. There is no shared database and no cross-database foreign key. That keeps failure and blast radius local, and it makes ownership obvious.

| Database | Engine | Prod HA | Replica |
|---|---|---|---|
| orders | PostgreSQL 16.4 | Multi-AZ primary | 1 read replica |
| payments | PostgreSQL 16.4 | Multi-AZ primary | 1 read replica |
| inventory | PostgreSQL 16.4 | Multi-AZ primary | 1 read replica |
| analytics | PostgreSQL 16.4 | Multi-AZ primary | 1 read replica |

Each module creates a KMS key, a DB subnet group, a security group, a parameter group, a writer secret, an optional reader secret and an optional read replica. The replica is created with `replicate_source_db` and the same KMS key. Backups are automated; production sets `deletion_protection = true` and keeps a final snapshot.

The application contract is environment variables (`DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, `DB_PASSWORD`) supplied by External Secrets. The sample apps only check whether `DB_HOST` exists; they do not ship a production persistence layer. That is deliberate: the repository demonstrates the platform and the secret flow, not a full order domain.

## Messaging and cache

Kafka is deployed with Strimzi in KRaft mode. There are three controller nodes and three broker nodes in staging/prod; test is scaled to one of each by the overlay. Topics are declared as `KafkaTopic` resources with replication factor 3 in staging/prod and 1 in test. The internal listener is TLS; client certificates and per-team users are a production follow-up.

Redis uses Bitnami Redis with replication and Sentinel. The AUTH password comes from Secrets Manager via External Secrets. NetworkPolicy allows only `apps`, `redis` and `observability` to reach 6379/9121.

## Delivery

Argo CD is installed separately because it must exist before it can reconcile itself. The root Application points at `gitops/envs/<env>`. Kustomize there includes:

- namespaces, AppProject and the two ApplicationSets;
- the platform overlay for that environment (gateway hosts, Karpenter role, Kafka sizing, external secret keys);
- child Applications created by the ApplicationSets for 16 infrastructure charts and 12 services.

Each service Application uses two sources: the chart path and a `ref: values` source. That lets Argo read values from the same Git commit without publishing a chart repository. Generated Application names follow `{{app}}-{{env}}`, for example `order-service-test` and `istiod-test`. The environment Kustomization replaces the whole environment generator list so one root app only ever creates that environment's Applications.

CI builds the 12 images in parallel and pushes SHA-tagged images only after a Trivy gate and SBOM generation. Signing is keyless with Cosign and GitHub OIDC. A promotion is a values-file change; Argo handles the rollout and self-heals drift.

## Reliability and failure domains

| Failure | Expected behaviour |
|---|---|
| One app pod dies | Deployment replaces it; PDB protects voluntary disruptions; HPA keeps capacity |
| One AZ fails | Multi-AZ RDS fails over; EKS nodes in other AZs continue; NAT is per AZ |
| Karpenter controller down | Existing nodes keep running; no new capacity until it recovers; managed group keeps system components alive |
| Kafka broker down | Replication factor 3 and min ISR 2 keep producing in staging/prod; test has no HA |
| Redis master down | Sentinel promotes a replica; clients reconnect |
| Certificate expiry | cert-manager renews 15 days before expiry; alerts should be added on `certmanager_certificate_expiration_timestamp_seconds` |
| Bad deployment | Argo rollback to the previous Git revision, or revert the values commit |

## Decisions and trade-offs

1. **Three separate RDS instances, not schemas on one instance.** Stronger isolation and independent scaling, at higher cost and more operational surface. This is the correct trade for a platform demonstration.
2. **Karpenter plus a small managed group.** Karpenter is excellent for elastic app capacity, but the platform should not depend on it for its own control plane. The managed group is the escape hatch.
3. **One Helm chart.** Twelve services share security and traffic defaults. Service-specific charts would duplicate probes, PDBs, NetworkPolicies and ServiceMonitors twelve times.
4. **Kustomize for environment composition, Helm for packaging.** Kustomize owns cluster-scoped and environment-specific overlays; Helm owns per-service release shape. Argo supports both without a third templating layer.
5. **Single-binary Loki for cost.** The README calls out the S3/distributed upgrade. A three-replica filesystem Loki would be more expensive and not actually more durable.

