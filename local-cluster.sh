#!/usr/bin/env bash
# Installs the platform, the gateway and the monolith into the current kubectl context (a local cluster: k3d, kind,
# Docker Desktop Kubernetes), namespace carsharing. Needs helm and kubectl. Load the images into the cluster first,
# for example `k3d image import carsharing/gateway:latest carsharing/monolith:latest`.
set -euo pipefail
cd "$(dirname "$0")"
NS=${NAMESPACE:-carsharing}
VALUES=${VALUES:-values-local.yaml}

kubectl get namespace "$NS" >/dev/null 2>&1 || kubectl create namespace "$NS"
# Keycloak imports the same realm files as Compose, once, on its first start.
kubectl -n "$NS" create configmap keycloak-realms --from-file=../compose/keycloak/realms \
  --dry-run=client -o yaml | kubectl apply -f -

for chart in gateway monolith; do helm dependency update "$chart" >/dev/null; done
helm upgrade --install carsharing-platform carsharing-platform -n "$NS" -f "$VALUES" --wait --timeout 10m
helm upgrade --install monolith monolith -n "$NS" -f "$VALUES" --wait --timeout 10m
helm upgrade --install gateway gateway -n "$NS" -f "$VALUES" --wait --timeout 5m
kubectl -n "$NS" get pods,svc,ingress
