# Enterprise EKS Data Platform

A production-shaped reference platform for running a small e-commerce estate on AWS: twelve FastAPI services, Amazon EKS with Karpenter, an Istio service mesh, three separated PostgreSQL data planes, Kafka, Redis, and a full observability and cost visibility stack.

This is deliberately more than a diagram. The repository contains the Terraform that builds the accounts, the Helm chart that runs a service, the GitOps tree that Argo CD reconciles, the application code, the tests, and the CI gates that build and sign every image.

> **Validation status:** Terraform has been formatted and validated, the Helm chart has been linted and rendered, all three Kustomize overlays have been built, kubeconform has validated the standard Kubernetes resources, the Python tests pass, and the CI workflow passes actionlint. **No AWS account was modified, no cluster was created, and no image was built or pushed.** Read [Validation](#validation) before treating this as deployed software.

## What is in the box

| Area | Implementation |
|---|---|
| AWS foundation | 3-AZ VPC, public/private/database subnets, one NAT gateway per AZ, flow logs, VPC endpoints, KMS-encrypted EKS secrets |
| Kubernetes | EKS 1.35, managed system node group, Karpenter for application capacity, EKS access entries, IRSA |
| Service mesh | Istio base, istiod, ingress gateway, strict mTLS, AuthorizationPolicy per service, retries, outlier detection, access logs |
| Data | Separate RDS PostgreSQL 16.4 instances for orders, payments, inventory and analytics; production read replicas; private DB subnets; Secrets Manager |
| Messaging and cache | Strimzi Kafka in KRaft mode (`kafka` namespace), Bitnami Redis with Sentinel (`redis` namespace) |
| Delivery | Argo CD app-of-apps, ApplicationSets for 12 services × 3 environments, Helm chart, Kustomize overlays |
| Observability | Prometheus, Alertmanager, Grafana, Loki, Promtail, Tempo, Kiali, Kubecost |
| Security | Private databases, SSM-only bastions, no inbound SSH, IRSA, NetworkPolicies, Kyverno, Trivy, Gitleaks, Checkov, Conftest, Cosign, SBOM |
| Access | Two bastions: one for kubectl/Helm, one for PostgreSQL; both use SSM Session Manager |

## Architecture

```mermaid
flowchart TB
  Internet[Internet] --> NLB[AWS NLB]
  NLB --> GW[Istio ingress gateway]
  GW --> APPS[apps namespace<br/>12 FastAPI services]
  APPS --> ORD[(Orders PostgreSQL)]
  APPS --> PAY[(Payments PostgreSQL)]
  APPS --> INV[(Inventory PostgreSQL)]
  APPS --> ANA[(Analytics PostgreSQL<br/>production only)]
  APPS --> KAFKA[Kafka / Strimzi]
  APPS --> REDIS[Redis / Sentinel]

  subgraph Observability
    PROM[Prometheus] --> GRAF[Grafana]
    LOKI[Loki] --> GRAF
    TEMPO[Tempo] --> GRAF
    KIALI[Kiali] --> GRAF
    KUBECOST[Kubecost] --> GRAF
  end

  subgraph Delivery
    GH[GitHub Actions] --> GHCR[GHCR + Cosign]
    ARGO[Argo CD] --> APPS
    ARGO --> Observability
  end

  TF[Terraform modules] --> EKS[EKS + Karpenter]
  TF --> ORD
  TF --> PAY
  TF --> INV
  TF --> ANA
```

Request flow: Route 53 wildcard → NLB → Istio gateway → VirtualService → service → read/write database or Kafka/Redis. Prometheus scrapes each service through a ServiceMonitor; Promtail ships logs to Loki; Tempo receives OTLP traces; Kiali reads the mesh; Kubecost reads Prometheus.

## The twelve services

| Service | Domain | Database |
|---|---|---|
| `api-gateway` | Edge routing | none |
| `auth-service` | Authentication | none |
| `catalog-service` | Product catalog | inventory (read) |
| `cart-service` | Shopping cart | none |
| `order-service` | Order lifecycle | orders |
| `payment-service` | Payments | payments |
| `inventory-service` | Stock | inventory |
| `shipping-service` | Fulfilment | orders |
| `notification-service` | Email/SMS fan-out | none |
| `analytics-service` | Reporting | analytics (production) |
| `search-service` | Search index | inventory (read) |
| `admin-service` | Back-office API | none |

Each service is a small FastAPI app created from `services/common/platform_common`. That is intentional: the platform is the subject, not twelve copies of CRUD code. The shared runtime exposes `/`, `/healthz`, `/readyz`, `/livez`, `/api/v1/items`, `/api/v1/status` and Prometheus `/metrics`.

## Repository layout

```text
06-enterprise-eks-data-platform/
├── .github/workflows/ci.yml       # 12-service matrix, scans, SBOM, signing, ci-gate
├── argocd/                        # Argo CD install values + root Application per env
├── charts/microservice/           # one hardened Helm chart for all services
├── docs/                          # architecture, operations, security, cost
├── gitops/
│   ├── base/                     # namespaces, AppProject, ApplicationSets
│   ├── envs/{test,staging,prod}/ # Kustomize root per environment
│   ├── platform/                 # Istio, Karpenter, Kafka, Redis, policies
│   └── values/{test,staging,prod}/ # environment and service values
├── policy/                        # Conftest/Kyverno policies
├── scripts/render_gitops.py       # Terraform outputs → GitOps values
├── services/
│   ├── common/                   # shared FastAPI runtime + tests
│   └── <twelve services>/        # app.py, Dockerfile, README
├── terraform/
│   ├── bootstrap/                # S3 state bucket, DynamoDB lock table, KMS
│   ├── modules/{network,eks,karpenter,rds,bastion}/
│   └── envs/{test,staging,prod}/ # root modules, backend config, tfvars
├── Makefile
└── pytest.ini
```

## Environments

| | test | staging | prod |
|---|---|---|---|
| VPC | `10.10.0.0/16` | `10.20.0.0/16` | `10.30.0.0/16` |
| EKS API | public, restricted CIDR | public, restricted CIDR | private only |
| System nodes | 2 × m6i.large | 2 × m6i.large | 3 × m6i.xlarge |
| Orders / payments / inventory | `db.t4g.micro`, 20 GiB | `db.t4g.small`, 50 GiB | `db.r6g.large`, 100 GiB |
| Read replicas | no | no | one per database |
| Analytics database | no | no | `db.r6g.xlarge` + read replica |
| Multi-AZ | no | no | yes |
| Backups | 1 day | 7 days | 14 days |
| Kafka | 1 controller + 1 broker | 3 + 3 | 3 + 3 |
| Redis replicas | 2 | 2 | 3 |

All databases live in the database subnets. Their security groups accept 5432 only from the EKS cluster security group, the Karpenter node security group, and the database bastion. There is no public RDS endpoint.

## Databases and secret paths

| Database | Terraform module | Writer secret | Reader secret |
|---|---|---|---|
| orders | `module.orders_db` | `eks-istio-data-platform/<env>/orders` | `.../orders-reader` |
| payments | `module.payments_db` | `eks-istio-data-platform/<env>/payments` | `.../payments-reader` |
| inventory | `module.inventory_db` | `eks-istio-data-platform/<env>/inventory` | `.../inventory-reader` |
| analytics (prod) | `module.analytics_db[0]` | `eks-istio-data-platform/prod/analytics` | `.../analytics-reader` |

Secret JSON has `host`, `port`, `dbname`, `username` and `password`. External Secrets syncs the writer secret into the service namespace as `<release>-db`; the Helm chart injects it with `envFrom`.

## Quick start

### 1. Prerequisites

- AWS CLI v2, Terraform 1.10+, kubectl 1.35+, Helm 3.17+, Kustomize 5.6+
- An AWS account with permission to create VPC, EKS, IAM, RDS, S3, KMS, Route 53 and Secrets Manager resources
- A public Route 53 hosted zone. This example uses `example.com`; replace it everywhere.
- A GitHub repository and a GHCR namespace. The defaults assume `sheakimran/eks-istio-data-platform`. If yours differs, update `IMAGE_PREFIX` in `.github/workflows/ci.yml`, the `repoURL` in `argocd/root-app-*.yaml`, `gitops/base/*appset.yaml` and `gitops/base/project.yaml`.

### 2. Bootstrap remote state

```bash
cd terraform/bootstrap
terraform init
terraform apply -var="region=us-east-1"
terraform output
```

Create the state bucket once per account. Copy the outputs into each environment backend file:

```bash
cd ../envs/test
cp backend.hcl.example backend.hcl
# edit bucket, kms_key_id and dynamodb_table
terraform init -backend-config=backend.hcl
```

`backend.hcl` is intentionally git-ignored. Repeat for staging and prod with different keys. The keys already differ (`terraform/envs/<env>/backend.hcl.example`).

### 3. Set account-specific values

Edit `terraform/envs/<env>/terraform.tfvars`:

- `admin_cidr` must be your real /32 for test and staging. It is not used when `endpoint_public_access = false` in prod.
- `region` and `cluster_version` can stay as shown.
- `tags` are placeholders; change `Owner` and `CostCenter`.

Then plan and apply one environment at a time:

```bash
cd terraform/envs/test
terraform plan -out=tfplan
terraform apply tfplan
```

The full test environment creates a VPC, an EKS cluster, Karpenter IAM/SQS, two bastions, three RDS instances, KMS keys and Secrets Manager entries. Expect roughly 25–40 minutes; RDS is the slow part. Do not apply all three environments at once until the first one is understood.

### 4. Point kubectl at the cluster

From your workstation (the test API endpoint is public but CIDR-restricted):

```bash
aws eks update-kubeconfig --name eks-istio-data-platform-test --region us-east-1
kubectl get nodes
```

From the EKS bastion, use its instance profile:

```bash
aws ssm start-session --target "$(terraform -chdir=terraform/envs/test output -raw eks_bastion_instance_id)"
aws eks update-kubeconfig --name eks-istio-data-platform-test --region us-east-1
kubectl get nodes
```

### 5. Render GitOps values

Terraform creates the role ARNs, queue name and cluster endpoint. Render them into the environment values and Kustomize overlay:

```bash
python scripts/render_gitops.py --env test --domain example.com
```

The script calls `terraform output -json` in `terraform/envs/test`, replaces the `__TOKEN__` placeholders, and rewrites `gitops/values/<env>/**` and `gitops/platform/overlays/<env>/**`. Commit the changed files before Argo CD syncs. If you later change the domain, rerun with `--domain yourdomain.com`.

### 6. Install Argo CD and the root app

```bash
./argocd/install/install.sh test
```

The script installs Argo CD with Helm, prints the initial admin password, and applies `argocd/root-app-test.yaml`. Argo CD then creates the platform Applications, the two ApplicationSets, namespaces, Istio, Kafka, Redis, observability and the twelve services.

Watch it converge:

```bash
kubectl -n argocd get applications -w
kubectl -n apps get deploy,pods
kubectl -n kafka get kafka,kafkanodepool
```

### 7. DNS and TLS

Get the ingress hostname:

```bash
kubectl -n istio-system get svc istio-ingressgateway
```

Create a wildcard `*.test.example.com` (and `test.example.com`) alias in Route 53 to that NLB. cert-manager uses the `letsencrypt-dns` ClusterIssuer and the `cert-manager` IRSA role to solve DNS-01. The gateway serves the resulting `wildcard-tls` secret.

Check:

```bash
kubectl -n istio-system get certificate,secret
kubectl -n istio-system get gateway
curl -fsS https://order-service.test.example.com/healthz
```

### 8. Access Grafana, Kiali and Kubecost

| UI | URL | Auth |
|---|---|---|
| Grafana | `https://grafana.test.example.com` | admin / value from `eks-istio-data-platform/test/grafana` |
| Kiali | `https://kiali.test.example.com/kiali` | token (use a service account token) |
| Kubecost | `https://kubecost.test.example.com` | chart defaults; put SSO in front for shared use |

Grafana credentials are generated by Terraform and synced by External Secrets; do not put them in Git.

## Database access through SSM

There is no inbound SSH. Both bastions have a public IP and an SSM-managed instance profile, but no inbound security-group rules.

```bash
# Interactive shell on the database bastion
aws ssm start-session --target "$(terraform -chdir=terraform/envs/test output -raw db_bastion_instance_id)"

# Forward the orders endpoint to your laptop. The SSM document runs on the bastion.
aws ssm start-session \
  --target "$(terraform -chdir=terraform/envs/test output -raw db_bastion_instance_id)" \
  --document-name AWS-StartPortForwardingSessionToRemoteHost \
  --parameters '{"host":["orders.xxxx.us-east-1.rds.amazonaws.com"],"portNumber":["5432"],"localPortNumber":["5432"]}'

# Read the password locally, never from a committed file
aws secretsmanager get-secret-value \
  --secret-id eks-istio-data-platform/test/orders \
  --query SecretString --output text | jq -r .password
```

Use the reader secret/endpoint for read-only analytics, reports and debugging. The writer endpoint is for the owning service only.

## Delivery flow

```text
pull request
  ├─ pytest (shared runtime + all 12 service modules)
  ├─ Terraform fmt/validate, TFLint, Checkov
  ├─ Gitleaks, Conftest/Kubernetes, Conftest/Terraform
  ├─ Helm lint/render, Kustomize build, kubeconform
  └─ actionlint

merge to main
  ├─ build 12 images in a fail-fast=false matrix
  ├─ Trivy CRITICAL/HIGH gate
  ├─ Syft SPDX SBOM artifact
  ├─ push to GHCR tagged with the commit SHA
  └─ keyless Cosign signature

promotion
  └─ update image tag in gitops/values/<env>/common.yaml → Argo CD sync
```

The matrix is in `.github/workflows/ci.yml`. The required check is `ci-gate`; it fails if pytest, the image matrix, or the security job does not succeed. Actions are pinned by major version here for readability; for stricter supply-chain control, pin each action to a commit SHA. Dependabot was intentionally not added to this portfolio.

Promotion is a Git change, not `kubectl set image`. The chart defaults to `1.0.0`; CI pushes the SHA tag. Set the tag in the target environment, review the Argo diff, then sync.

## Security controls

- **Identity:** IRSA for EBS CSI, External Secrets, cert-manager, Karpenter controller and node role. No static AWS keys in the cluster.
- **Database:** private subnets, `publicly_accessible = false`, KMS encryption, automated backups, deletion protection in prod, separate credentials per database.
- **Bastions:** SSM only; no inbound port 22; encrypted gp3 root volumes; IMDSv2 required.
- **Network:** default-deny style NetworkPolicies for apps, Kafka and Redis; DB access limited by security-group references; Istio strict mTLS and per-service AuthorizationPolicy.
- **Admission:** Kyverno policies for non-root, no `:latest`, resource limits (audit) and no host namespaces. The chart also enforces non-root, read-only root filesystem, dropped capabilities and no service-account token mount.
- **Supply chain:** Trivy, SBOM, Cosign, Gitleaks, Conftest and kubeconform gates; Checkov findings are uploaded for triage.
- **Secrets:** External Secrets Operator + Secrets Manager; Grafana and Redis bootstrap passwords generated by Terraform.

Details and gaps: [docs/security.md](docs/security.md).

## Observability and cost

Prometheus scrapes Kubernetes, Istio and every service. Grafana ships with the kube-prometheus-stack dashboards; Loki receives pod logs through Promtail; Tempo receives OTLP on 4317/4318; Kiali visualises mesh traffic and mTLS; Kubecost allocates cluster spend by namespace, workload and label.

Open Grafana → Explore → Loki and query `{namespace="apps"}`. For traces, send OTLP to `tempo.observability.svc.cluster.local:4317`. The sample apps expose metrics only; wire the OTel SDK if you want spans from application code.

Kubecost needs a Prometheus endpoint and, for accurate cloud cost, an AWS cost allocation integration. The chart is installed but not connected to a CUR bucket in this repository.

## Validation

Run locally:

```bash
pytest
terraform fmt -check -recursive terraform
make validate
helm lint charts/microservice
helm template order-service charts/microservice -n apps \
  -f gitops/values/test/common.yaml -f gitops/values/test/order-service.yaml >/dev/null
kustomize build gitops/envs/test >/dev/null
```

Performed in this workspace:

| Check | Result |
|---|---|
| Python tests | 15 passed |
| Terraform `fmt` + `validate` | test, staging, prod valid |
| Helm lint/template | passed |
| Kustomize build | test, staging, prod passed |
| Kubeconform | 42 resources per env; 14 valid, 28 custom resources skipped (Istio, External Secrets, Karpenter, Kyverno, Strimzi), 0 invalid |
| Conftest Kubernetes | 210 tests passed |
| Conftest Terraform | 72 tests passed (modules + bootstrap) |
| actionlint | passed |
| Checkov | run locally; high-value findings fixed (RDS enhanced monitoring, auto minor upgrades, tag propagation, log retention, default SG deny); remaining items are documented exceptions such as test-only Multi-AZ and bastion public IPs |

Not performed: AWS apply, live EKS/RDS/Kafka, Argo CD sync, DNS-01 issuance, image build/push/sign, runtime load test, or Kubecost accuracy validation. The Terraform is structurally valid, not proven against a real account.

## Production gaps to close before real traffic

1. Replace the placeholder domain, ACME email and admin CIDR; confirm the Route 53 zone and cert-manager DNS permissions.
2. Move state buckets to a dedicated security account and add S3 access logging / Object Lock if your policy requires it.
3. Use AWS Load Balancer Controller with a static NLB IP or an Elastic IP; the in-tree NLB annotation works but offers less control.
4. Replace the single-binary Loki filesystem backend with S3 plus distributed mode for HA; the current layout is a cost-conscious demo.
5. Configure Tempo with S3 and a retention policy; local storage is not durable beyond the PVC.
6. Connect Kubecost to the AWS Cost and Usage Report and configure SSO for Grafana, Kiali and Kubecost.
7. Add OTel SDK instrumentation to the services; Tempo is installed but application spans are not emitted by the sample code.
8. Decide on Kafka authentication and authorization users and issue client certificates; the current listener is TLS with a super-user placeholder.
9. Run Checkov, TFLint and Trivy cleanly, apply your organisation’s tag and backup policies, and test restore procedures.
10. Add a real domain model, database migrations and integration tests; the services are intentionally thin.

## Teardown

Delete in reverse order: Argo CD applications → DNS records → Terraform environment → bootstrap state bucket (only when you are certain no state is needed). Production has deletion protection and final snapshots; disabling that is a deliberate, audited change.

```bash
# Remove the root app first so Argo does not recreate resources during destroy
kubectl delete -f argocd/root-app-test.yaml
cd terraform/envs/test
terraform destroy
```

RDS final snapshots and KMS keys can outlive the stack; review them before closing the project.

## Documentation

- [Architecture](docs/architecture.md)
- [Operations runbook](docs/runbook.md)
- [Security model](docs/security.md)
- [Cost notes](docs/cost.md)

## License

MIT. See [LICENSE](LICENSE).