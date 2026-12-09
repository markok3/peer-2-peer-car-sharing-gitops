# Kubernetes (Helm)

Written in migration step 2 (D12, like the course's section 17 charts) for the monolith and the gateway, and completed
in step 12 (`docs/architecture/migration-step-12-kubernetes-v1.md`): one chart per deployable, checked from scratch on
a local k3s cluster in Docker. Since `migration-step-12-kubernetes-v2-frontend-one-address.md` the web app runs in the
cluster too, and the whole app is on one address; since `migration-step-12-kubernetes-v3-staff-console.md` the staff
console as well, on its own address. Docker Compose (`deploy/compose`) stays the everyday way to develop.

```
carsharing-common/     library chart: Deployment (probes, envFrom the shared ConfigMap/Secret and the deployable's
                       own Secret), Service, Secret, labels
carsharing-platform/   shared ConfigMap + Secret, Ingress, and for a local cluster Postgres (one database and user per
                       service), Kafka (KRaft), Keycloak (renters, hosts, staff and services realms; the login theme),
                       S3Mock (on a volume), smtp4dev, Grafana LGTM (off)
gateway/               a route per service (no catch-all)
frontend/              the web app (image carsharing/frontend, built from the frontend repo's Dockerfile)
staff/                 the staff console (image carsharing/staff, built from the staff repo's Dockerfile), its own Ingress
trips/                 Booking, Payments, Inspections, Damage claims, Balances (8081; the monolith until step 11)
media/ notifications/ community/ support/ catalog/ accounts/      one chart per service (8082 ... 8089)
values-local.yaml      the environment's global values, passed to every chart
local-cluster.sh       installs everything into the current kubectl context (POSIX sh: also runs inside a k3s node)
local-secrets.sh       your provider keys from .env.local into local-secrets/<chart>.yaml (ignored by Git)
```

## One address

The Ingress is the only way in, and everything is on one origin, so the browser needs no CORS:

| Path | Goes to |
|---|---|
| `/api/auth/**` | the web app (its login, Auth.js) |
| `/api/**`, `/ws` | the gateway |
| `/auth/**` | Keycloak (the login theme looks like part of the app) |
| `/<bucket>/**` | S3Mock, locally (its own Ingress, which drops the web app's cookies) |
| everything else | the web app |

That address is **one value, `global.appPublicUrl`** (`values-local.yaml`: `http://localhost:8070`). Everything
follows it: Keycloak's public URL and the tokens' issuer (`<appPublicUrl>/auth`), the login theme's links, the web
app's `AUTH_URL`, CORS and the image URLs (`global.s3PublicUrl` overrides those, for a CDN). The realm files use the
same value through `${CARSHARING_APP_URL:http://localhost:3000}` (redirect URIs, web origins, logout), which Compose
sets for its Keycloak too; Keycloak reads them on its first import only.

## The staff console's address

The staff console is the one exception: **its own host, `global.staffPublicUrl`** (`values-local.yaml`:
`http://staff.localhost:8070`), on the same Ingress controller with its own Ingress (chart `staff`). Its own host keeps
its login cookies apart from the web app's and, in production (`staff.example.com`), lets the IP allow-list or VPN sit
on that Ingress alone. Everything on that host goes to the console, which calls the gateway and Keycloak by Service
name from its server; the browser goes to Keycloak's staff login under `<appPublicUrl>/auth` and comes back. The same
value sets the staff realm's redirect (`${CARSHARING_STAFF_APP_URL:http://localhost:3001}` in the realm file) and the
staff links in Notifications' emails (`STAFF_APP_URL`). `*.localhost` reaches this machine in Chrome, Edge and Firefox
without a hosts entry; Safari needs `127.0.0.1 staff.localhost` in `/etc/hosts`. A Keycloak that imported the staff
realm before gets the redirect with
`KEYCLOAK_EXEC="kubectl -n carsharing exec deploy/keycloak --" STAFF_APP_URL=http://staff.localhost:8070 scripts/keycloak-staff-app.sh`.

## Secrets

Each chart has `env` (database name, the URLs of the services it asks) and `secrets` (database user and password,
its client secret in the Keycloak realm `services`; local development values only). Your real test keys (Stripe for
Trips, Twilio for Notifications and Accounts) stay in the repository's `.env.local`: `local-secrets.sh` writes them to
`local-secrets/<chart>.yaml`, which Git ignores and `local-cluster.sh` adds to that chart. The web app's public keys
(Maps, Stripe's publishable key) are built into its image from the frontend's `.env.local` (frontend README). In
production a chart gets `existingSecret` instead and nothing secret goes through Helm.

## Local cluster

```bash
./mvnw -DskipTests package jib:dockerBuild                          # images carsharing/<deployable>:latest
(cd ../peer-2-peer-car-sharing-frontend && docker build -t carsharing/frontend \
  $(grep -E '^NEXT_PUBLIC_(GOOGLE_MAPS_API_KEY|GOOGLE_MAPS_MAP_ID|STRIPE_PUBLISHABLE_KEY)=' .env.local | sed 's/^/--build-arg /') .)
docker build -t carsharing/staff ../peer-2-peer-car-sharing-staff     # the staff console (STAFF=false leaves it out)
# any local cluster; for example k3s in Docker, Ingress on http://localhost:8070:
docker run -d --name carsharing-k3s --privileged --memory 8g -p 6445:6443 -p 8070:80 \
  rancher/k3s:v1.34.1-k3s1 server --disable metrics-server
docker save carsharing/gateway carsharing/trips carsharing/media carsharing/notifications carsharing/community \
  carsharing/support carsharing/catalog carsharing/accounts carsharing/frontend carsharing/staff \
  | docker exec -i carsharing-k3s ctr -n k8s.io images import -
# the login theme (built in the frontend repo's keycloak-theme/), copied onto the node
docker cp ../peer-2-peer-car-sharing-frontend/keycloak-theme/dist_keycloak/carsharing-keycloak-theme.jar \
  carsharing-k3s:/opt/carsharing/carsharing-keycloak-theme.jar
docker exec carsharing-k3s chmod 644 /opt/carsharing/carsharing-keycloak-theme.jar
deploy/k8s/local-cluster.sh --set keycloak.themeJarHostPath=/opt/carsharing/carsharing-keycloak-theme.jar
scripts/seed-demo.sh http://localhost:8070 http://localhost:8070/auth   # with the fake providers (fixed phone code)
deploy/k8s/local-secrets.sh && deploy/k8s/local-cluster.sh ...          # then your Stripe and Twilio keys
```

Open http://localhost:8070 and log in as `bo.renter@example.com` / `renter-demo-pass` or, on the host side,
`ana.host@example.com` / `host-demo-pass`. The staff console is http://staff.localhost:8070 (`admin@example.com` /
`admin`, a supervisor; development only).

`local-cluster.sh` installs the platform, then the services one at a time (seven JVMs starting together on one small
node starve each other past their startup probes), then the gateway, the web app and the staff console. The realm files become the
`keycloak-realms` ConfigMap (create it from the host or inside the node, not from a macOS `tar` without
`COPYFILE_DISABLE=1`, which adds `._*` files Keycloak can't parse). A later `helm upgrade` of the platform needs the
same `--set keycloak.themeJarHostPath=...` again, or Keycloak restarts without the login theme. `k9s` with the cluster's kubeconfig shows the pods,
logs and events.

## Production (not built yet)

The same picture with a real domain as `global.appPublicUrl` (and `global.staffPublicUrl`, behind an IP allow-list
or VPN): TLS from cert-manager on the Ingress, several replicas
of the web app, the gateway and the busy services with an HPA, images from a CDN (`global.s3PublicUrl`), deploys from
CI. Still to build (`docs/architecture/migration-step-12-kubernetes-v1.md`, "Production"): `values-prod.yaml` with the
infrastructure switched off in favour of operators (Strimzi Kafka with three brokers, ACLs and `KafkaTopic` resources;
CloudNativePG with backups), a managed or replicated Redis (`redis.enabled: false` and `config.REDIS_HOST`), Secrets from Sealed Secrets or External Secrets, a Keycloak image with the login theme,
PodDisruptionBudgets, NetworkPolicies (only the Ingress reaches the gateway, `/internal` only from its callers) and
Grafana dashboards (consumer lag, outbox backlog, p95 per route, circuit breakers).
