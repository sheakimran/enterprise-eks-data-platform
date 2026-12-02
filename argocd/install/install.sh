#!/usr/bin/env bash
# Installs Argo CD plus the root application for one environment.
set -euo pipefail

ENV_NAME="${1:-test}"
ARGO_VERSION="${ARGO_VERSION:-7.8.0}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

echo ">> Installing Argo CD ${ARGO_VERSION} into cluster for ${ENV_NAME}"
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null
helm repo update argo >/dev/null

helm upgrade --install argocd argo/argo-cd \
  --namespace argocd --create-namespace \
  --version "${ARGO_VERSION}" \
  --values "${REPO_ROOT}/argocd/install/values.yaml" \
  --set "configs.params.server\.insecure=true" \
  --wait --timeout 10m

echo ">> Retrieving admin password"
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath="{.data.password}" | base64 -d
echo

echo ">> Applying root application for ${ENV_NAME}"
kubectl apply -f "${REPO_ROOT}/argocd/root-app-${ENV_NAME}.yaml"

echo ">> Argo CD UI: kubectl -n argocd port-forward svc/argocd-server 8080:80"

