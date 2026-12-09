# Kubernetes (Helm)

Written in migration step 2 (D12, like the course's section 17 charts) for the monolith and the gateway, and completed
in step 12 (`docs/architecture/migration-step-12-kubernetes-v1.md`): one chart per deployable, checked from scratch on
a local k3s cluster in Docker. Docker Compose (`deploy/compose`) stays the everyday way to run it locally.

```
carsharing-common/     library chart: Deployment (probes, envFrom the shared ConfigMap/Secret and the deployable's
                       own Secret), Service, Secret, labels
carsharing-platform/   shared ConfigMap + Secret, Ingress (/api, /ws -> gateway; /auth -> Keycloak; /<bucket> -> S3Mock),
                       and for a local cluster Postgres (one database and user per service), Kafka (KRaft), Keycloak
                       (renters, hosts, staff and services realms), S3Mock, smtp4dev, Grafana LGTM (off)
gateway/               the only deployable the Ingress reaches; a route per service (no catch-all)
trips/                 Booking, Payments, Inspections, Damage claims, Balances (8081; the monolith until step 11)
media/ notifications/ community/ support/ catalog/ accounts/      one chart per service (8082 ... 8089)
values-local.yaml      the environment's global values, passed to every chart
local-cluster.sh       installs everything into the current kubectl context (POSIX sh: also runs inside a k3s node)
```

Each service chart has `env` (database name, the URLs of the services it asks) and `secrets` (database user and
password, its client secret in the Keycloak realm `services`, provider keys; local development values only). In
production a chart gets `existingSecret` instead and nothing secret goes through Helm.

## Local cluster

```bash
./mvnw -DskipTests package jib:dockerBuild                         # images carsharing/<deployable>:latest
# any local cluster; for example k3s in Docker, Ingress on http://localhost:8070:
docker run -d --name carsharing-k3s --privileged --memory 7g -p 6445:6443 -p 8070:80 \
  rancher/k3s:v1.34.1-k3s1 server --disable metrics-server
docker save carsharing/gateway carsharing/trips carsharing/media carsharing/notifications carsharing/community \
  carsharing/support carsharing/catalog carsharing/accounts | docker exec -i carsharing-k3s ctr -n k8s.io images import -
deploy/k8s/local-cluster.sh --set global.keycloakPublicUrl=http://localhost:8070/auth \
  --set global.s3PublicUrl=http://localhost:8070
scripts/seed-demo.sh http://localhost:8070 http://localhost:8070/auth
```

`local-cluster.sh` installs the platform, then the services one at a time (seven JVMs starting together on one small
node starve each other past their startup probes), then the gateway. The realm files become the `keycloak-realms`
ConfigMap (create it from the host or inside the node, not from a macOS `tar` without `COPYFILE_DISABLE=1`, which adds
`._*` files Keycloak can't parse). `k9s` with the cluster's kubeconfig shows the pods, logs and events.

## Production (not built yet)

What the plan's step 12 asks before this runs anywhere real, kept as the next piece of work
(`docs/architecture/migration-step-12-kubernetes-v1.md`, "Production"): `values-prod.yaml` with the infrastructure
switched off in favour of operators (Strimzi Kafka with three brokers, ACLs and `KafkaTopic` resources; CloudNativePG
with backups), Secrets from Sealed Secrets or External Secrets, the login theme jar for Keycloak, TLS, HPA for the
gateway, media and catalog, PodDisruptionBudgets, NetworkPolicies (only the Ingress reaches the gateway, `/internal`
only from its callers) and Grafana dashboards (consumer lag, outbox backlog, p95 per route, circuit breakers).
