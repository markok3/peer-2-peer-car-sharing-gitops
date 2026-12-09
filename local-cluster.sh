#!/bin/sh
# Installs the platform, the eight deployables and the gateway into the current kubectl context (a local cluster:
# k3s/k3d, kind, Docker Desktop Kubernetes), namespace carsharing. Needs helm and kubectl. Load the images into the
# cluster first, for example
#   k3d image import carsharing/gateway:latest carsharing/trips:latest carsharing/media:latest ...
# Order: the platform (Postgres, Kafka, Keycloak, S3Mock, smtp4dev), then the services one by one (each waits for its
# own readiness: Flyway, Kafka topics), then the gateway. The services find each other by Service name.
set -eu
cd "$(dirname "$0")"
NS=${NAMESPACE:-carsharing}
VALUES=${VALUES:-values-local.yaml}
SERVICES=${SERVICES:-trips media notifications community support catalog accounts}
# Arguments are more helm flags for every release, for example --set global.keycloakPublicUrl=http://localhost:8070/auth

kubectl get namespace "$NS" >/dev/null 2>&1 || kubectl create namespace "$NS"
# Keycloak imports the same realm files as Compose (renters, hosts, staff and services), once, on its first start.
kubectl -n "$NS" create configmap keycloak-realms --from-file=../compose/keycloak/realms \
  --dry-run=client -o yaml | kubectl apply -f -

for chart in gateway $SERVICES; do helm dependency update "$chart" >/dev/null; done
helm upgrade --install carsharing-platform carsharing-platform -n "$NS" -f "$VALUES" "$@" --wait --timeout 10m
# One service at a time: seven JVMs starting together on one small node starve each other past their startup probes.
for svc in $SERVICES; do
  helm upgrade --install "$svc" "$svc" -n "$NS" -f "$VALUES" "$@" --wait --timeout 15m
done
helm upgrade --install gateway gateway -n "$NS" -f "$VALUES" "$@" --wait --timeout 5m
kubectl -n "$NS" get pods,svc,ingress
