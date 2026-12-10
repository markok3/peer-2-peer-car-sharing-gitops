# peer-2-peer-car-sharing-gitops

The Kubernetes setup of the car sharing app, as a GitOps repository: every Helm chart (the backend's deployables, the
web app, the staff console, the platform and the monitoring), the values of each environment and the Argo CD
Applications that deploy them. Argo CD deploys `main` from GitHub. The code lives in three other repositories, which
only build images: `peer-2-peer-car-sharing` (backend, Jib), `peer-2-peer-car-sharing-frontend` and
`peer-2-peer-car-sharing-staff` (Dockerfiles), all checked out next to this one. Their CI (step 12 v7, backend
`docs/architecture/migration-step-12-kubernetes-v7-ci-cd-release-please-and-ghcr.md`) pushes each released image to
GitHub Container Registry (`ghcr.io/markok3/carsharing-<name>`) and commits its tag into
`environments/local/images.yaml` here.

History: the charts were written in the backend's `deploy/k8s` (migration step 2, then step 12: v1 charts, v2 the web
app on one address, v3 the staff console) and split out with their history in step 12 v5. The design documents stay
in the backend's `docs/architecture/` (`migration-step-12-kubernetes-v1.md` ... `-v4-argocd-and-monitoring.md`,
`-v5-gitops-repository.md`). Docker Compose (backend `deploy/compose`) stays the everyday way to develop.

```
charts/
  carsharing-common/      library chart: Deployment (probes, envFrom the shared ConfigMap/Secret, the deployable's own
                          Secret and the optional <name>-local Secret), Service, Secret, labels
  carsharing-platform/    shared ConfigMap + Secret, Ingress, and for a local cluster Postgres (one database and user per
                          service), Kafka (KRaft), Keycloak (renters, hosts, staff and services realms; the login theme),
                          Redis, S3Mock (on a volume), smtp4dev, Grafana LGTM (traces and logs, on a volume)
  gateway/                a route per service (no catch-all)
  frontend/               the web app (image ghcr.io/markok3/carsharing-frontend, from the frontend repo's Dockerfile)
  staff/                  the staff console (ghcr.io/markok3/carsharing-staff, from the staff repo's Dockerfile), its own Ingress
  trips/                  Booking, Payments, Inspections, Damage claims, Balances (8081; the monolith until step 11)
  media/ notifications/ community/ support/ catalog/ accounts/      one chart per service (8082 ... 8089)
  carsharing-monitoring/  ServiceMonitors for the Spring deployables, the Kafka exporter, the Grafana dashboards
environments/local/
  values.yaml             the environment's global values, passed to every carsharing chart
  images.yaml             each deployable's image tag (global.imageTags.<name>), written by the code repositories' CI
  kube-prometheus-stack.yaml   Prometheus and Grafana (upstream chart), small
  argocd.yaml             Argo CD (upstream chart), small
environments/gcp/          the GKE cluster on Google Cloud (step 12 v9, section "Google Cloud (GKE)"): values, images,
                          Traefik, cert-manager, Sealed Secrets, the Let's Encrypt issuer and the sealed Secrets
argocd/
  root-app.yaml           the root Application (app of apps)
  apps/                   one Application per release (values.yaml: repository, branch, autoSync)
scripts/
  local-cluster.sh        installs the app into the current kubectl context (POSIX sh: also runs inside a k3s node)
  local-secrets.sh        your provider keys from the backend's .env.local (local-secrets/, --apply: Secrets)
  install-monitoring.sh   kube-prometheus-stack and carsharing-monitoring
  install-argocd.sh       Argo CD and the root Application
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

That address is **one value, `global.appPublicUrl`** (`environments/local/values.yaml`: `http://localhost:8070`). Everything
follows it: Keycloak's public URL and the tokens' issuer (`<appPublicUrl>/auth`), the login theme's links, the web
app's `AUTH_URL`, CORS and the image URLs (`global.s3PublicUrl` overrides those, for a CDN). The realm files use the
same value through `${CARSHARING_APP_URL:http://localhost:3000}` (redirect URIs, web origins, logout), which Compose
sets for its Keycloak too; Keycloak reads them on its first import only.

## The staff console's address

The staff console is the one exception: **its own host, `global.staffPublicUrl`** (`environments/local/values.yaml`:
`http://staff.localhost:8070`), on the same Ingress controller with its own Ingress (chart `staff`). Its own host keeps
its login cookies apart from the web app's and, in production (`staff.example.com`), lets the IP allow-list or VPN sit
on that Ingress alone. Everything on that host goes to the console, which calls the gateway and Keycloak by Service
name from its server; the browser goes to Keycloak's staff login under `<appPublicUrl>/auth` and comes back. The same
value sets the staff realm's redirect (`${CARSHARING_STAFF_APP_URL:http://localhost:3001}` in the realm file) and the
staff links in Notifications' emails (`STAFF_APP_URL`). `*.localhost` reaches this machine in Chrome, Edge and Firefox
without a hosts entry; Safari needs `127.0.0.1 staff.localhost` in `/etc/hosts`. A Keycloak that imported the staff
realm before gets the redirect with
`KEYCLOAK_EXEC="kubectl -n carsharing exec deploy/keycloak --" STAFF_APP_URL=http://staff.localhost:8070 scripts/keycloak-staff-app.sh`
(in the backend repository).

## Secrets

Each chart has `env` (database name, the URLs of the services it asks) and `secrets` (database user and password,
its client secret in the Keycloak realm `services`; local development values only). Your real test keys (Stripe for
Trips, Twilio for Notifications and Accounts) stay in the backend's `.env.local` and never come here:

- `scripts/local-secrets.sh --apply` writes them into the Secrets `<chart>-local` in the cluster (kubectl), which every
  deployable reads last. Helm and Argo CD never own those Secrets, so a sync from Git keeps them. Restart the
  deployments afterwards (`kubectl -n carsharing rollout restart deploy/trips deploy/notifications deploy/accounts`).
- Without `--apply` it only writes `local-secrets/<chart>.yaml` (ignored by Git), which `local-cluster.sh` adds to that
  chart: the way before Argo CD.

**The registry login** (step 12 v7): the images in GitHub Container Registry are private, so every deployable's pod
names the Secret `ghcr-pull` (`global.imagePullSecrets`). `scripts/local-secrets.sh --apply` makes it from
`GHCR_USERNAME` and `GHCR_PULL_TOKEN` in the backend's `.env.local`: a classic GitHub token (Settings → Developer
settings → Personal access tokens → Tokens (classic)) with only `read:packages`. Like the provider keys it never goes
through Helm, Argo CD or Git.

The web app's public keys (Maps, Stripe's publishable key) are built into its image: by CI from the frontend
repository's Actions variables, by hand from the frontend's `.env.local` (frontend README). Grafana's admin password and Argo CD's are generated in the cluster; the GitHub token Argo CD reads
this repository with is a Secret you create (below). In production a chart gets `existingSecret` instead and nothing
secret goes through Helm or Git.

## Local cluster

```bash
# images: CI pushes them to ghcr.io at the tags in environments/local/images.yaml (the code repositories' Release
# workflows; run each by hand once for the first images). Without the registry, see "Without the registry" below.
# any local cluster; for example k3s in Docker, Ingress on http://localhost:8070. 11 GB: the app needs about 6.5 GB,
# monitoring and Argo CD about 1.5 GB more (an 8 GB node was OOM-killing JVMs)
docker run -d --name carsharing-k3s --privileged --memory 11g -p 6445:6443 -p 8070:80 \
  rancher/k3s:v1.34.1-k3s1 server --disable metrics-server
# the login theme (built in the frontend repo's keycloak-theme/), copied onto the node
docker cp ../peer-2-peer-car-sharing-frontend/keycloak-theme/dist_keycloak/carsharing-keycloak-theme.jar \
  carsharing-k3s:/opt/carsharing/carsharing-keycloak-theme.jar
docker exec carsharing-k3s chmod 644 /opt/carsharing/carsharing-keycloak-theme.jar
scripts/local-secrets.sh --apply                                      # the registry login, Stripe and Twilio keys
scripts/local-cluster.sh --set keycloak.themeJarHostPath=/opt/carsharing/carsharing-keycloak-theme.jar
(cd ../peer-2-peer-car-sharing && scripts/seed-demo.sh http://localhost:8070 http://localhost:8070/auth)
scripts/install-monitoring.sh                                         # Prometheus and Grafana
scripts/install-argocd.sh                                             # Argo CD, from then on deploys from Git
```

Open http://localhost:8070 and log in as `bo.renter@example.com` / `renter-demo-pass` or, on the host side,
`ana.host@example.com` / `host-demo-pass`. The staff console is http://staff.localhost:8070 (`admin@example.com` /
`admin`, a supervisor; development only).

`local-cluster.sh` installs the platform, then the services one at a time (seven JVMs starting together on one small
node starve each other past their startup probes), then the gateway, the web app and the staff console. The realm
files (backend `deploy/compose/keycloak/realms`, `BACKEND_DIR`) become the `keycloak-realms` ConfigMap (create it from
the host or inside the node, not from a macOS `tar` without `COPYFILE_DISABLE=1`, which adds `._*` files Keycloak
can't parse). A later `helm upgrade` of the platform needs the same `--set keycloak.themeJarHostPath=...` again, or
Keycloak restarts without the login theme (Argo CD passes it as a parameter). `k9s` with the cluster's kubeconfig
shows the pods, logs and events.

**A new image** comes from a release in a code repository: its CI pushes `<version>-<short sha>` to ghcr.io and
commits that tag to `environments/local/images.yaml`; Argo CD shows the deployable OutOfSync until you Sync it. Roll
back by putting an earlier tag back in that file. `git pull` before you push here: CI commits to `main` too.

**Without the registry** (offline, or an image not released yet): build it under the registry's name with the tag
`latest` and import it into the node; a deployable without an entry in `images.yaml` runs `global.imageTag` (`latest`).

```bash
(cd ../peer-2-peer-car-sharing && ./mvnw -DskipTests package jib:dockerBuild) && for n in gateway trips media \
  notifications community support catalog accounts; do docker tag carsharing/$n ghcr.io/markok3/carsharing-$n; done
(cd ../peer-2-peer-car-sharing-frontend && docker build -t ghcr.io/markok3/carsharing-frontend \
  $(grep -E '^NEXT_PUBLIC_(GOOGLE_MAPS_API_KEY|GOOGLE_MAPS_MAP_ID|STRIPE_PUBLISHABLE_KEY)=' .env.local | sed 's/^/--build-arg /') .)
docker build -t ghcr.io/markok3/carsharing-staff ../peer-2-peer-car-sharing-staff
docker save $(for n in gateway trips media notifications community support catalog accounts frontend staff; do \
  echo ghcr.io/markok3/carsharing-$n; done) | docker exec -i carsharing-k3s ctr -n k8s.io images import -
```

## Argo CD

http://argocd.localhost:8070, user `admin`, password:
`kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d`.

The root Application `carsharing-apps` (`argocd/root-app.yaml`) deploys `argocd/apps` from GitHub, which makes one
Application per release with the same names `local-cluster.sh` and `install-monitoring.sh` use, so Argo CD takes over
what is already installed: `carsharing-platform`, `trips`, `media`, `notifications`, `community`, `support`, `catalog`,
`accounts`, `gateway`, `frontend`, `staff`, `carsharing-monitoring` and `kube-prometheus-stack`.

- **It reads GitHub, not this folder.** Nothing reaches the cluster through Argo CD until `main` is pushed. Argo CD
  looks for new commits every 3 minutes ("Refresh" in the UI to look now).
- **Read access** to this private repository: a read-only SSH deploy key (GitHub → repository Settings → Deploy keys,
  "Allow write access" off). Argo CD reads the repository as `git@github.com:markok3/peer-2-peer-car-sharing-gitops.git`.
  The private key exists only in the cluster's Secret, never in Git or on disk. To make a new one (another cluster, or
  to replace it), generate it straight into the Secret and add the printed public key as a deploy key:

  ```bash
  ssh-keygen -q -t ed25519 -N "" -C argocd-carsharing -f /tmp/argocd-key
  kubectl -n argocd create secret generic repo-carsharing-gitops --from-literal=type=git     --from-literal=url=git@github.com:markok3/peer-2-peer-car-sharing-gitops.git     --from-file=sshPrivateKey=/tmp/argocd-key --dry-run=client -o yaml | kubectl apply -f -
  kubectl -n argocd label secret repo-carsharing-gitops argocd.argoproj.io/secret-type=repository --overwrite
  rm /tmp/argocd-key; cat /tmp/argocd-key.pub
  ```
- **Sync is manual for now** (`autoSync: false` in `argocd/apps/values.yaml`): an Application whose Git version differs
  from the cluster shows OutOfSync with the diff, and changes the cluster only when you press Sync. Once everything is
  Synced, set `autoSync: true` and push: Argo CD then syncs by itself and undoes changes made by hand (self-heal).
  Prune stays off, so a file removed from Git never deletes anything by itself. The root Application syncs itself.
- Argo CD itself is installed by `install-argocd.sh` (Helm), not by Argo CD.

## Monitoring (Prometheus and Grafana)

Grafana: http://grafana.localhost:8070, user `admin`, password:
`kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d`.

kube-prometheus-stack (`environments/local/kube-prometheus-stack.yaml`) in namespace `monitoring`: Prometheus (30 s
scrapes, 3 days, 2 GB volume), Grafana, the operator, kube-state-metrics and node-exporter; no Alertmanager, and no
scrapes of the control plane k3s runs inside one process. `charts/carsharing-monitoring` adds:

- a ServiceMonitor for the gateway and the seven services: each answers `/actuator/prometheus` (Micrometer); a new
  Spring deployable goes into `springServices` in its `values.yaml`;
- the Kafka exporter: consumer lag per group, topic and partition;
- the dashboards (folder "Carsharing", JSON in `charts/carsharing-monitoring/dashboards/`):
  - **Spring services**: up, requests per second, 5xx share, p95 per service and the slowest routes, 4xx, JVM heap and
    GC, CPU, threads, Hikari connections, Kafka listeners, container memory against its limit, restarts;
  - **Gateway**: requests per route and status, rate limits (429 per route: the Redis token buckets answer 429 with
    `Retry-After`), p95 per path, the routes' circuit breakers and fallbacks;
  - **Circuit breakers**: every Resilience4j breaker (gateway routes, catalog → trips, support → catalog, ...);
  - **Kafka**: lag per group and topic, messages in per topic, consumption per group.
  - **Business** (step 12 v6): what each service counts from its own domain events (`carsharing_*` meters, backend
    `BusinessMetrics`): bookings (requested, confirmed, cancelled by whom, completed, value), trip payments and
    refunds, failed payments and disputes, security deposits, payouts, extra-km charges and disputes, damage claims
    and their collection, accounts, listings, reviews, messages and support cases. Counters start at 0 with each pod.

Grafana's own "Kubernetes / Compute Resources" dashboards show each pod's memory and CPU (what `kubectl top` would,
which needs the metrics-server this cluster runs without).

## Traces and logs (Tempo and Loki)

Every Spring deployable sends its traces and its log lines over OTLP to `otel-lgtm` (Grafana LGTM, in the platform
chart, 3 GB volume) at `global.otel.tracesUrl` / `logsUrl`; a chart opts out with `otelEnabled: false`. The same
Grafana has Tempo and Loki as data sources (`additionalDataSources` in `kube-prometheus-stack.yaml`):

- **A request's trace:** every API answer carries `X-Trace-Id` (the gateway). Explore → Tempo → TraceQL
  `{ trace:id = "<id>" }`, or Search by service (`gateway`, `trips`, ...). One booking is one trace: gateway → trips
  (HTTP), trips → Kafka (producer spans) → notifications, community, support (consumer spans) and their listeners.
- **Its logs:** "Logs for this span" on a span, or Explore → Loki `{service_name="trips"} | trace_id="<id>"`; a log
  line links back to its trace. The console still prints `[traceId-spanId]` on every line (`kubectl logs`).
- Not traced on purpose: `/actuator/**` (Prometheus scrapes, probes) and Spring Security's filter spans.
- otel-lgtm's own Grafana: `kubectl -n carsharing port-forward svc/otel-lgtm 3000` (no login), http://localhost:3000.

## Google Cloud (GKE)

Step 12 v9 (backend `docs/architecture/migration-step-12-kubernetes-v9-gke-on-google-cloud.md`): the same charts on a
GKE Standard cluster, with HTTPS on nip.io names of a reserved IP until there is a domain.

| What | Where |
|---|---|
| Google Cloud project | `p2p-carsharing-1213` (free trial credit) |
| Cluster | `carsharing`, zone `europe-west1-b`, 2 × e2-standard-4 (autoscales 2 to 3); kubectl context `gke-carsharing` |
| Web app | https://carsharing.35-241-232-189.nip.io (Keycloak under `/auth`) |
| Staff console | https://staff.35-241-232-189.nip.io |
| Static IP | `carsharing-ingress`, 35.241.232.189, on Traefik's LoadBalancer Service |
| Photos | bucket `gs://p2p-carsharing-1213-media` through its S3 API (HMAC key of the service account `carsharing-media`); `public/` readable by anyone |
| Keycloak image | `europe-west1-docker.pkg.dev/p2p-carsharing-1213/carsharing/carsharing-keycloak` (`images/keycloak/`: Keycloak + the login theme) |
| Argo CD | root Application `argocd/root-app-gcp.yaml` (`argocd/apps` with `values-gcp.yaml`), not public |

**Always name the context** (`--context=gke-carsharing`): the kubeconfig has no current context on purpose, so a
command meant for the local cluster never reaches the cloud one. gcloud, kubectl's GKE plugin and Docker's credential
helper need the Cloud SDK's `bin` on `PATH`; the commands below assume `gcloud config set project p2p-carsharing-1213`.

What `values-gcp.yaml` adds to the local apps: 2 replicas of the web app, an HPA on the gateway (2 to 4) and Trips
(2 to 3, ShedLock keeps its jobs single), pods spread over the nodes (`global.topologySpread`), PodDisruptionBudgets
(`carsharing-common` 0.5.0), TLS on both Ingresses, and five more Applications: Traefik (ingress-nginx is retired),
cert-manager, Sealed Secrets, `cluster-issuers` (Let's Encrypt over HTTP-01) and `sealed-secrets-carsharing`.

**Reaching Argo CD and Grafana** (no public address):

```sh
kubectl --context=gke-carsharing -n argocd port-forward svc/argocd-server 8080:80            # http://localhost:8080
kubectl --context=gke-carsharing -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
kubectl --context=gke-carsharing -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80   # http://localhost:3000
kubectl --context=gke-carsharing -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d
```

**Secrets.** Every Secret is a SealedSecret in `environments/gcp/sealed-secrets/`, made by
`scripts/gcp-seal-secrets.sh` from the backend's `.env.local` (the `GCP_*` values: the bucket's HMAC key, the
web apps' `AUTH_SECRET`s, Keycloak's admin password, the cloud Stripe webhooks' signing secrets; plus the provider
keys the local cluster uses). To change one: edit `.env.local`, run the script, commit the changed files, Argo CD
applies them:

```sh
PATH="<Cloud SDK>/bin:$PATH" KUBESEAL=<path to kubeseal> sh scripts/gcp-seal-secrets.sh
```

Only the controller in the cluster can open them. **Keep a copy of its key outside Git** (made once, in
`~/.kube/gke-carsharing-sealed-secrets-key.yaml`): a new cluster that gets it (`kubectl apply -f` before Argo CD
installs the controller) opens the same files; without it, seal everything again.

**Building it again from nothing** (what step 12 v9 did, in order):

1. Project, billing, APIs `container`, `compute`, `storage`, `artifactregistry`; the static IP; the cluster
   (`gcloud container clusters create carsharing --zone europe-west1-b --machine-type e2-standard-4 --num-nodes 2
   --enable-autoscaling --min-nodes 2 --max-nodes 3 --disk-type pd-balanced --disk-size 50`); the Artifact Registry
   repository and the Keycloak image; the bucket (CORS for both hosts, uploads/ deleted after a day, `public/` for
   `allUsers`) and its service account with an HMAC key.
2. `helm upgrade --install argocd argo/argo-cd --version 10.20.6 -n argocd --create-namespace -f environments/gcp/argocd.yaml`,
   then the repository Secret `argocd/repo-carsharing-gitops` (section "Argo CD").
3. Namespaces `carsharing` (with the ConfigMap `keycloak-realms` from the backend's `deploy/compose/keycloak/realms`)
   and `monitoring` (Secret `grafana-admin`), then `kubectl apply -f argocd/root-app-gcp.yaml`.
4. Once the Sealed Secrets controller runs: restore its key (above) or run `scripts/gcp-seal-secrets.sh` and push.
5. Stripe test mode: a webhook endpoint for `/api/v1/webhooks/payments` and an event destination (thin events) for
   `/api/v1/webhooks/payout-accounts` on the new host; their signing secrets go into `.env.local` and get sealed.
6. Change the staff realm's default admin password (it is public now).

**Costs and switching it off.** About 250 USD a month while it runs (two e2-standard-4 nodes are most of it; the
zonal cluster's fee is covered by the free tier). To stop paying for the nodes, keep the cluster and its data and
scale the node pool to 0, and back:

```sh
gcloud container clusters update carsharing --zone europe-west1-b --no-enable-autoscaling --node-pool default-pool
gcloud container clusters resize carsharing --zone europe-west1-b --node-pool default-pool --num-nodes 0
gcloud container clusters resize carsharing --zone europe-west1-b --node-pool default-pool --num-nodes 2
gcloud container clusters update carsharing --zone europe-west1-b --enable-autoscaling --min-nodes 2 --max-nodes 3 --node-pool default-pool
```

The disks (about 12 USD a month), the IP and the load balancer (about 20 USD) are still billed while the nodes are
at 0. Not done yet: CI writing `environments/gcp/images.yaml` (it copies the local tags by hand), a real domain,
Cloud SQL or operators instead of the in-cluster Postgres and Kafka, backups.

## Production (not built yet)

The same picture with a real domain as `global.appPublicUrl` (and `global.staffPublicUrl`, behind an IP allow-list
or VPN): TLS from cert-manager on the Ingress, several replicas
of the web app, the gateway and the busy services with an HPA, images from a CDN (`global.s3PublicUrl`), its own `environments/prod/images.yaml`
written by CI (step 12 v7 builds and deploys to local). Still to build (backend `docs/architecture/migration-step-12-kubernetes-v1.md`, "Production"):
`environments/prod/` with the
infrastructure switched off in favour of operators (Strimzi Kafka with three brokers, ACLs and `KafkaTopic` resources;
CloudNativePG with backups), a managed or replicated Redis (`redis.enabled: false` and `config.REDIS_HOST`), Secrets from Sealed Secrets or External Secrets, a Keycloak image with the login theme,
PodDisruptionBudgets, NetworkPolicies (only the Ingress reaches the gateway, `/internal` only from its callers),
Alertmanager with alert rules, the outbox backlog as a metric, and Argo CD logins through Keycloak.
