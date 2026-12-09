#!/bin/sh
# Installs Prometheus and Grafana (kube-prometheus-stack) and our part (charts/carsharing-monitoring: ServiceMonitors,
# Kafka exporter, dashboards) into namespace monitoring of the current kubectl context (step 12 v4). Run once on a new
# cluster; after that Argo CD keeps both (argocd/apps), so later changes go through Git.
# Grafana: http://grafana.localhost:8070, user admin, the password generated here into the Secret monitoring/grafana-admin.
set -eu
cd "$(dirname "$0")/.."
NS=${MONITORING_NAMESPACE:-monitoring}
KPS_VERSION=${KPS_VERSION:-94.6.0}       # the same version as argocd/apps/values.yaml

helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null 2>&1 || true
helm repo update prometheus-community >/dev/null
kubectl get namespace "$NS" >/dev/null 2>&1 || kubectl create namespace "$NS"

# Grafana's admin password: generated once, kept in the cluster only
if ! kubectl -n "$NS" get secret grafana-admin >/dev/null 2>&1; then
  password=$(head -c 24 /dev/urandom | base64 | tr -d '/+=' | cut -c1-24)
  kubectl -n "$NS" create secret generic grafana-admin \
    --from-literal=admin-user=admin --from-literal=admin-password="$password" >/dev/null
  echo "Grafana admin password generated into the Secret $NS/grafana-admin"
fi

helm upgrade --install kube-prometheus-stack prometheus-community/kube-prometheus-stack --version "$KPS_VERSION" \
  -n "$NS" -f environments/local/kube-prometheus-stack.yaml --wait --timeout 10m
helm upgrade --install carsharing-monitoring charts/carsharing-monitoring -n "$NS" --wait --timeout 5m

kubectl -n "$NS" get pods,ingress
echo
echo "Grafana: http://grafana.localhost:8070  (user admin; password:"
echo "  kubectl -n $NS get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d )"
