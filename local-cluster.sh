#!/bin/sh
# Installs the platform, the eight deployables, the gateway, the web app and the staff console into the current kubectl context (a local cluster:
# k3s/k3d, kind, Docker Desktop Kubernetes), namespace carsharing. Needs helm and kubectl. Load the images into the
# cluster first, for example
#   k3d image import carsharing/gateway:latest carsharing/trips:latest carsharing/media:latest ...
# Order: the platform (Postgres, Kafka, Keycloak, S3Mock, smtp4dev), then the services one by one (each waits for its
# own readiness: Flyway, Kafka topics), then the gateway, then the web app (image carsharing/frontend from the frontend
# repo's Dockerfile; FRONTEND=false leaves it out) and the staff console (image carsharing/staff from the staff repo's
# Dockerfile, on global.staffPublicUrl; STAFF=false leaves it out). The services find each other by Service name.
set -eu
cd "$(dirname "$0")"
NS=${NAMESPACE:-carsharing}
VALUES=${VALUES:-values-local.yaml}
SERVICES=${SERVICES:-trips media notifications community support catalog accounts}
FRONTEND=${FRONTEND:-true}
STAFF=${STAFF:-true}
# Arguments are more helm flags for every release, for example --set global.appPublicUrl=https://carshare.example
# (the one public address everything follows; values-local.yaml has http://localhost:8070)

kubectl get namespace "$NS" >/dev/null 2>&1 || kubectl create namespace "$NS"
# Keycloak imports the same realm files as Compose (renters, hosts, staff and services), once, on its first start.
kubectl -n "$NS" create configmap keycloak-realms --from-file=../compose/keycloak/realms \
  --dry-run=client -o yaml | kubectl apply -f -

for chart in gateway frontend staff $SERVICES; do helm dependency update "$chart" >/dev/null; done
helm upgrade --install carsharing-platform carsharing-platform -n "$NS" -f "$VALUES" "$@" --wait --timeout 10m
# One service at a time: seven JVMs starting together on one small node starve each other past their startup probes.
for svc in $SERVICES; do
  # the provider keys from .env.local, when local-secrets.sh wrote them (Stripe, Twilio); else the fake providers
  extra=""
  [ -f "local-secrets/$svc.yaml" ] && extra="-f local-secrets/$svc.yaml"
  # shellcheck disable=SC2086
  helm upgrade --install "$svc" "$svc" -n "$NS" -f "$VALUES" $extra "$@" --wait --timeout 15m
done
helm upgrade --install gateway gateway -n "$NS" -f "$VALUES" "$@" --wait --timeout 5m
if [ "$FRONTEND" = true ]; then
  helm upgrade --install frontend frontend -n "$NS" -f "$VALUES" "$@" --wait --timeout 5m
fi
if [ "$STAFF" = true ]; then
  helm upgrade --install staff staff -n "$NS" -f "$VALUES" "$@" --wait --timeout 5m
fi
kubectl -n "$NS" get pods,svc,ingress
