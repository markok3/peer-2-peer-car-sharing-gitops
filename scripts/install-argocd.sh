#!/bin/sh
# Installs Argo CD into namespace argocd of the current kubectl context and applies the root Application
# (argocd/root-app.yaml), which deploys argocd/apps from GitHub: one Application per release (step 12 v4).
# Argo CD: http://argocd.localhost:8070, user admin, password in the Secret argocd/argocd-initial-admin-secret.
# Before anything syncs, Argo CD needs read access to the private repository (README, "Argo CD": the Secret
# argocd/repo-carsharing-gitops with a read-only GitHub token), and main must be pushed: Argo CD reads GitHub.
set -eu
cd "$(dirname "$0")/.."
NS=${ARGOCD_NAMESPACE:-argocd}
ARGOCD_CHART_VERSION=${ARGOCD_CHART_VERSION:-10.20.6}     # Argo CD 3.6

helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
helm repo update argo >/dev/null
kubectl get namespace "$NS" >/dev/null 2>&1 || kubectl create namespace "$NS"
helm upgrade --install argocd argo/argo-cd --version "$ARGOCD_CHART_VERSION" -n "$NS" \
  -f environments/local/argocd.yaml --wait --timeout 10m
kubectl apply -f argocd/root-app.yaml

kubectl -n "$NS" get pods,ingress
echo
echo "Argo CD: http://argocd.localhost:8070  (user admin; password:"
echo "  kubectl -n $NS get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d )"
