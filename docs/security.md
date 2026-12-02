# Security model

This document describes what the repository enforces, what it only recommends, and what it does not protect against. The distinction matters more than a long list of tools.

## Trust boundaries

| Boundary | Control |
|---|---|
| Internet → ingress | Route 53, AWS NLB, Istio gateway TLS, WAF is **not** included |
| Ingress → workloads | Istio AuthorizationPolicy, strict mTLS, NetworkPolicy |
| Workloads → AWS APIs | IRSA; no node-instance-profile credentials for pods |
| Workloads → databases | Private RDS, security-group references, TLS enforced by parameter group |
| Humans → cluster | SSM Session Manager to a bastion, then `kubectl`; no public SSH |
| Humans → databases | SSM port forwarding; credentials from Secrets Manager |
| CI → registry | GitHub OIDC keyless Cosign; GHCR token scoped to the workflow |
| Git → cluster | Argo CD from a protected branch; no ad-hoc kubectl in the normal path |

## Identity and access

IRSA roles are created for:

- EBS CSI driver (`AmazonEBSCSIDriverPolicy`),
- External Secrets (`secretsmanager:GetSecretValue`/`DescribeSecret` on the account secrets),
- cert-manager (Route 53 change/list permissions),
- Karpenter controller (EC2, SQS, IAM instance-profile read, pricing, SSM),
- Karpenter nodes (`AmazonEKSWorkerNodePolicy`, ECR read, CNI).

No long-lived AWS access keys are mounted into pods. The EKS access entry for the bastion maps its IAM role to a Kubernetes group with a read/write policy for operational use. That policy is broad by design because the bastion is the break-glass host; restrict it further if your operators use SSO roles.

The Terraform state bucket is encrypted with KMS, versioned, blocked from public access, and locked with DynamoDB. It is still a high-value target: production state contains database endpoints and secret ARNs, not plaintext passwords (those are generated in RDS and stored in Secrets Manager). Protect the bucket with a bucket policy that denies non-TLS access and restricts principals to your delivery roles.

## Network controls

- Databases have no internet route and `publicly_accessible = false`.
- The database security group has no egress and accepts 5432 only by security-group reference.
- The default security group in each VPC is managed to have no rules.
- EKS nodes live in private subnets. Test and staging expose the EKS API publicly but restricted to `admin_cidr`; production sets `endpoint_public_access = false`.
- Bastions sit in public subnets with public IPs so SSM can reach them, but their security group has no ingress rules. Public IP is an SSM transport requirement, not an application entry point.
- VPC endpoints cover ECR, S3, STS, CloudWatch Logs, Secrets Manager, SSM and KMS. NAT remains for other egress.
- NetworkPolicies default to allowing DNS and then explicitly allow ingress from the gateway and monitoring namespaces. Kafka and Redis have their own policies.

## Secrets

External Secrets Operator runs in `external-secrets`. A `ClusterSecretStore` uses the IRSA role and reads from Secrets Manager. The following are synced:

| Namespace | Kubernetes secret | Source |
|---|---|---|
| `apps` | `<service>-db` | writer secret for the owning database |
| `observability` | `grafana-admin` | `<project>/<env>/grafana` |
| `redis` | `redis-auth` | `<project>/<env>/redis` |

Secrets are not committed. Terraform generates the Grafana and Redis bootstrap passwords with `random_password` and writes them to Secrets Manager. The RDS master password is generated inside the RDS module and written to Secrets Manager; it is marked sensitive in Terraform state but Terraform state encryption is the only protection there.

Gaps: Secrets Manager automatic rotation is not configured. RDS rotation requires a rotation Lambda or a rotation workflow; until then, rotate by updating the secret and the database password together. Treat this as a production blocker for long-lived credentials.

## Workload hardening

The Helm chart sets:

- `runAsNonRoot: true`, fixed non-root UID/GID, `readOnlyRootFilesystem: true`,
- `allowPrivilegeEscalation: false`, all Linux capabilities dropped,
- `seccompProfile: RuntimeDefault`,
- `automountServiceAccountToken: false` unless the service needs AWS access,
- CPU/memory requests and limits, HPA and PDB,
- readiness/liveness/startup probes,
- a dedicated ServiceAccount and NetworkPolicy.

Kyverno policies add cluster-level checks for non-root, no `:latest`, resource limits, host namespaces and host path mounts. The `require-resources` policy is in Audit mode so it does not block platform charts; switch it to Enforce once every namespace is compliant.

## Supply chain

`.github/workflows/ci.yml` runs:

1. `pytest` for the shared runtime and all twelve service wrappers.
2. Terraform `fmt`, `validate`, TFLint, Checkov (reporting).
3. Gitleaks over full history.
4. Conftest for Kubernetes and Terraform policies.
5. Helm lint/render, Kustomize build, kubeconform.
6. actionlint.
7. A 12-service Docker matrix: build, Trivy CRITICAL/HIGH gate, SPDX SBOM, GHCR push on main/tags, keyless Cosign signature.

The images are tagged with the commit SHA, not `latest`. Trivy blocks on fixable CRITICAL/HIGH OS and library findings. The SBOM is attached as a workflow artifact; production should also attest it and verify signatures at admission with Kyverno or Sigstore Policy Controller.

Gaps: actions are pinned by major version, not commit SHA. Enable Renovate or Dependabot outside this portfolio if your policy requires automated pin updates. The workflow does not run a DAST scan or a container runtime security agent.

## Detection and response

Available: EKS control-plane audit logs, VPC flow logs, CloudWatch Container Insights metrics, Prometheus alerts, Loki logs, Kiali mTLS status and Kubecost anomaly signals. Not included: GuardDuty, Security Hub, CloudTrail organization trail, or a SIEM. The separate AWS landing-zone project in this portfolio covers those account-level controls.

Minimum alerts to add before production: certificate expiry < 14 days, RDS free storage < 20%, RDS connections > 80% of max, Kafka under-replicated partitions > 0, Redis master failover, Argo CD application degraded, and 5xx rate above the service SLO.

## Threat table

| Threat | Mitigation | Residual risk |
|---|---|---|
| Public database scan | Private subnets, no public endpoint, SG references | Misconfigured SG change |
| Stolen pod credentials | IRSA scoped per service account, no node credentials | Over-broad IRSA policy |
| Lateral movement | NetworkPolicy + strict mTLS + AuthorizationPolicy | A compromised istiod or CNI |
| Malicious image | Trivy gate, Cosign signing, Kyverno admission | No signature verification yet |
| Secret in Git | Gitleaks, External Secrets, `.gitignore` for backend files | A developer pasting a secret into values |
| Deleted database | Deletion protection and final snapshot in prod | Accidental `terraform destroy` with protection disabled |
| Compromised CI token | Short-lived GITHUB_TOKEN, keyless signing, environment protection recommended | No branch protection in this repo |
| DoS on ingress | NLB and Istio rate limits are not configured | Add WAF/rate limiting |

## Production checklist

- [ ] Separate AWS accounts per environment, Organizations SCPs, CloudTrail to a log archive.
- [ ] Restrict the Terraform state bucket to CI and break-glass roles; enable access logging.
- [ ] Add Secrets Manager rotation and test it.
- [ ] Pin GitHub Actions to SHAs and protect `main` with required `ci-gate`.
- [ ] Add image signature verification in Kyverno.
- [ ] Put WAF and rate limiting in front of the NLB, or use AWS Load Balancer Controller with WAF.
- [ ] Enable GuardDuty, Security Hub and Config; route findings to an on-call channel.
- [ ] Add OTel tracing and SLO alerts; test paging.
- [ ] Run a restore drill for every database and a node/AZ failure game day.

