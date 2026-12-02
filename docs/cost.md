# Cost notes

This is an order-of-magnitude estimate for `us-east-1`, not a quote. Prices change; use the AWS Pricing Calculator and Kubecost with your own account.

## Main drivers

| Component | Test | Staging | Prod |
|---|---|---|---|
| EKS control plane | $73/mo | $73/mo | $73/mo |
| Managed system nodes | 2 × m6i.large | 2 × m6i.large | 3 × m6i.xlarge |
| Karpenter app capacity | burst | burst | burst/consolidated |
| NAT gateways | 3 | 3 | 3 |
| RDS primaries | 3 × db.t4g.micro | 3 × db.t4g.small | 3 × db.r6g.large Multi-AZ |
| RDS replicas | 0 | 0 | 3 × db.r6g.large |
| Analytics | 0 | 0 | 1 × db.r6g.xlarge + replica |
| Bastions | 2 × t3.micro | 2 × t3.micro | 2 × t3.small |
| NLB | 1 | 1 | 1 |
| Observability | Prometheus/Grafana/Loki/Tempo PVCs | same | larger |

Rough monthly compute floor (on-demand, excluding storage, data transfer, Kafka and observability):

- test: about **$500–800**.
- staging: about **$700–1,100**.
- prod: about **$2,500–4,000** before replicas and analytics; with both, budget **$4,000–6,000+**.

The prod database line alone can exceed the rest of the cluster. Multi-AZ doubles the instance-hour cost and storage; read replicas add another instance plus storage. This is why the environment matrix keeps replicas and analytics out of test/staging.

## Controls already in the code

- Karpenter consolidation and Spot for general workloads; only Kafka uses on-demand.
- Separate databases per environment; test uses burstable instances and 1-day backups.
- One NAT per AZ (not one per subnet), with VPC endpoints to reduce NAT data processing.
- Loki single-binary with a PVC, not a replicated filesystem.
- Kubecost installed for namespace and workload allocation.

## Controls to add

1. AWS Budgets with alerts at 50/80/100% and a separate budget for data transfer.
2. Kubecost cloud integration (CUR) for actual amortized cost, including commitments.
3. Savings Plans or Reserved Instances for the baseline system nodes and prod RDS; do not commit the bursty Karpenter capacity.
4. S3 lifecycle rules for Loki/Tempo if you move to object storage; retain 30 days hot and 90 days cold.
5. Delete idle environments on a schedule; a stopped EKS cluster still costs the control plane and NAT.
6. Use gp3 and right-size RDS storage; autoscaling is capped by `max_allocated_storage`.
7. Set Prometheus and Loki retention deliberately; observability storage grows silently.

## Teardown savings

`terraform destroy` removes the VPC, EKS, RDS, bastions and NAT. The state bucket and DynamoDB table are in `terraform/bootstrap`; they cost cents but should be removed only after the state is no longer needed. RDS final snapshots and KMS keys can persist; check them.

## Kubecost queries to start with

- `sum(node_total_hourly_cost)` by cluster.
- `sum(container_memory_allocation_bytes)` by namespace.
- `sum(namespace_cpu_hourly_cost)` for `apps`, `kafka`, `observability`.
- Idle cost: `sum(idle_cost)`; if it is high, consolidate NodePools.

