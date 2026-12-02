# Operations runbook

This is the on-call view. Commands assume the repository root and the test environment; replace `test` with `staging` or `prod` and set the matching kubeconfig context. Use `kubectl config current-context` before every destructive command.

## First response

1. Confirm the blast radius: `kubectl -n apps get deploy,pods` and `kubectl -n argocd get applications`.
2. Check Argo CD sync and health before changing anything. A degraded app may be a failed sync, not a bad image.
3. Check the ingress path: `kubectl -n istio-system get pods,svc`, then `kubectl -n apps get virtualservice`.
4. Check recent changes: `git log --oneline -10`, Argo CD history, image tag in `gitops/values/<env>/common.yaml`.
5. If the incident is data loss or a failed database, stop application writes before debugging.

## Deploy a new image

CI pushes `ghcr.io/<owner>/eks-istio-data-platform/<service>:<sha>` on merge to `main`. To deploy:

```bash
# 1. Set the tag for one service or all services
vim gitops/values/test/order-service.yaml   # image.tag: <sha>

# 2. Commit and push; Argo CD auto-syncs if enabled
git add gitops/values/test/order-service.yaml
git commit -m "deploy(order-service): <sha>"
git push

# 3. Watch the rollout
kubectl -n apps rollout status deploy/order-service --timeout=5m
kubectl -n apps get pods -l app.kubernetes.io/name=order-service
```

If auto-sync is disabled, use the Argo CD UI or `argocd app sync order-service-test`. Prefer that over `kubectl set image`, which Argo will revert.

## Roll back

```bash
git revert <bad-commit>
git push
# or, in Argo CD, select the previous healthy history entry and roll back
```

For a single service, `kubectl -n apps rollout undo deploy/order-service` is a temporary mitigation, but Argo will restore Git state. The Git revert is the durable fix.

## Service is unhealthy

```bash
kubectl -n apps describe pod -l app.kubernetes.io/name=order-service
kubectl -n apps logs deploy/order-service --tail=100
kubectl -n apps logs deploy/order-service -c istio-proxy --tail=100
kubectl -n apps get events --sort-by=.lastTimestamp | tail -30
```

| Symptom | Check |
|---|---|
| `CreateContainerConfigError` | ExternalSecret not synced; `kubectl -n apps get externalsecret`; secret name/path in values |
| CrashLoopBackOff | app logs; missing `DB_HOST`/`REDIS_HOST`; read-only filesystem writing somewhere it should not |
| 503 from gateway | empty Service endpoints, VirtualService host mismatch, AuthorizationPolicy too strict |
| 500 from app | downstream database/Kafka; timeouts in the DestinationRule |
| Pending pods | Karpenter NodePool limits, unschedulable taints, insufficient capacity |

## Database failover and recovery

RDS Multi-AZ failover is automatic in prod. The writer DNS endpoint changes; applications reconnect if their pool retries. Confirm:

```bash
aws rds describe-db-instances \
  --db-instance-identifier eks-istio-data-platform-prod-orders \
  --query "DBInstances[0].{Status:DBInstanceStatus,MultiAZ:MultiAZ,Endpoint:Endpoint.Address}"
```

For a read replica promotion (manual, last resort):

```bash
aws rds promote-read-replica \
  --db-instance-identifier eks-istio-data-platform-prod-orders-replica
```

Then update the writer secret/endpoint and restart the owning service. Promotion is one-way; document the new topology in Terraform or import it before the next apply. Do not run `terraform apply` blindly during a failover.

Restore from a snapshot into a new instance, validate, then change the secret endpoint. Never restore over the live writer. The Terraform module creates a final snapshot when deletion protection is enabled.

Connection saturation:

```sql
SELECT count(*), state FROM pg_stat_activity GROUP BY state;
SELECT pid, now() - query_start AS age, query FROM pg_stat_activity WHERE state <> 'idle' ORDER BY age DESC LIMIT 10;
```

Kill a runaway query only after confirming the owner: `SELECT pg_terminate_backend(<pid>);`.


## Kafka

```bash
kubectl -n kafka get kafka,kafkanodepool,pods
kubectl -n kafka logs kafka-broker-0 -c kafka --tail=100
kubectl -n kafka exec -it kafka-broker-0 -- bin/kafka-topics.sh --bootstrap-server localhost:9092 --describe
```

Under-replicated partitions are expected briefly during a broker restart. If they stay above zero, check node pressure, PVC latency and NetworkPolicy. Do not delete a PVC to "fix" a broker; you will lose its log. Scale the node pool or replace the broker and let replication catch up.

## Redis

```bash
kubectl -n redis get pods,svc
kubectl -n redis exec -it redis-node-0 -- redis-cli -a "$REDIS_PASSWORD" info replication
kubectl -n redis logs statefulset/redis-node --tail=100
```

Sentinel promotes a replica automatically. If clients do not reconnect, check the service and the `redis-auth` secret, then restart the client deployment. Never run `FLUSHALL` on a shared instance.

## Certificate and DNS

```bash
kubectl -n istio-system get certificate,certificaterequest,order
kubectl -n istio-system describe certificate wildcard-tls
kubectl -n cert-manager logs deploy/cert-manager --tail=100
```

DNS-01 failures are usually Route 53 permissions, a wrong hosted zone, or the domain not delegated. Test with `dig +short _acme-challenge.test.example.com TXT`. The cert-manager IRSA role needs `route53:ChangeResourceRecordSets` and `route53:GetChange`; the module grants these. If the certificate is stuck, delete the failed `CertificateRequest` (not the `Certificate`) and let cert-manager retry.

## Node and capacity

```bash
kubectl get nodes -o wide
kubectl get nodepool,nodeclaim
kubectl -n karpenter logs deploy/karpenter --tail=100
kubectl get events -A --field-selector reason=FailedScheduling
```

If Karpenter cannot launch, check the controller role, interruption queue, subnet/SG discovery tags, and EC2 service quotas. If the system managed group is full, Karpenter cannot schedule its own controller; temporarily scale the managed group or drain a node to free capacity. Do not delete NodeClaims manually unless you accept disruption.

## Argo CD

```bash
kubectl -n argocd get applications
kubectl -n argocd describe application order-service-test
argocd app get order-service-test
argocd app diff order-service-test
argocd app sync order-service-test --prune
```

`OutOfSync` with no diff usually means a mutating webhook or controller changed a field. Add the field to `ignoreDifferences` only after understanding why. Never disable self-heal to hide drift.

If Argo cannot read Git, check the repository credential secret and network egress. If it cannot reach the cluster, check the in-cluster destination and the argocd service account.

## Bastion access

```bash
aws ssm describe-instance-information \
  --filters "Key=tag:Name,Values=*db-bastion*" \
  --query "InstanceInformationList[].InstanceId"
aws ssm start-session --target <instance-id>
```

If the session fails: the instance has no SSM agent heartbeat, the instance profile lacks `AmazonSSMManagedInstanceCore`, or the VPC has no route to the SSM endpoints/NAT. The bastion has no inbound SSH by design; do not open 22 to troubleshoot.

## Upgrade Kubernetes or add-ons

1. Read the EKS and add-on release notes; check the Kubernetes version skew policy.
2. Upgrade the control plane with Terraform (`cluster_version`), one minor at a time.
3. Upgrade the managed node group and Karpenter NodePools; drain nodes and let workloads reschedule.
4. Upgrade Istio, then the ingress gateway, one minor at a time. Watch mTLS and VirtualService behaviour.
5. Upgrade Argo CD and the observability stack after the platform is stable.
6. Run the smoke test after each step; keep the previous values in Git for rollback.

## Smoke test

```bash
for svc in api-gateway auth-service catalog-service cart-service order-service payment-service \
           inventory-service shipping-service notification-service analytics-service search-service admin-service; do
  curl -fsS "https://${svc}.test.example.com/healthz" || echo "FAIL ${svc}"
done
```

Also check `/metrics` is scraped (Prometheus target UP), a trace reaches Tempo, and a log line appears in Loki for a synthetic request.

## Incident checklist

- [ ] Declare severity and owner; start a timeline.
- [ ] Stop writes if data integrity is at risk.
- [ ] Confirm whether the cause is infrastructure, deployment, or dependency.
- [ ] Prefer rollback over forward-fix under pressure.
- [ ] Communicate impact and next update time.
- [ ] Capture evidence before cleanup (events, logs, Argo diff, DB metrics).
- [ ] Add a regression test, alert or policy after recovery.
- [ ] Schedule a blameless review within 48 hours.

