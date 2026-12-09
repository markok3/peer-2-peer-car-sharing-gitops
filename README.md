# Kubernetes (Helm) skeleton

Written in migration step 2 (D12, like the course's section 17 charts) and checked once on a throwaway k3s cluster
in Docker: every pod ready, seed, booking flow and chat over `/ws` through the Ingress. **The Kubernetes setup
itself is the last step of the migration (step 12, Marko, 2026-12-09)**: until then the deployables run in Docker
Compose (`deploy/compose`), and new services get a chart here only when step 12 starts.

```
carsharing-common/     library chart: Deployment (probes, envFrom the shared ConfigMap/Secret), Service, labels
carsharing-platform/   shared ConfigMap + Secret, Ingress (/api, /ws -> gateway; /auth -> Keycloak; /<bucket> -> S3Mock),
                       and for a local cluster Postgres, Kafka (KRaft), Keycloak, S3Mock, smtp4dev, Grafana LGTM (off)
gateway/, monolith/    one chart per deployable (monolith: 1 replica, Recreate)
values-local.yaml      the environment's global values, passed to every chart
local-cluster.sh       installs everything into the current kubectl context
```

Images come from `./mvnw -DskipTests package jib:dockerBuild` and must be loaded into the cluster
(`k3d image import ...`, `kind load docker-image ...`). The realm files become the `keycloak-realms` ConfigMap
(`local-cluster.sh`; create it from the host, not from a macOS `tar`, which adds `._*` files Keycloak can't parse).
Open for step 12: values-prod.yaml, operators (CloudNativePG, Strimzi), the login theme jar for Keycloak, TLS,
resource tuning, HPA, and one chart per extracted service.
