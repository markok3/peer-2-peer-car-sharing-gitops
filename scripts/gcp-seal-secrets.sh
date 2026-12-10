#!/bin/sh
# The GKE cluster's Secrets as SealedSecrets (step 12 v9): reads the backend's .env.local (like local-secrets.sh) and
# writes environments/gcp/sealed-secrets/<name>.yaml, encrypted with the public key of the cluster's Sealed Secrets
# controller (kubeseal). Those files are safe in Git: only that controller can open them. Commit and push them; Argo CD
# (application sealed-secrets-carsharing) applies them and the controller makes the Secrets. Restart a deployment to
# pick up a changed Secret.
#   KUBE_CONTEXT=gke-carsharing scripts/gcp-seal-secrets.sh [path/to/.env.local]
# The Secrets:
#   ghcr-pull                       the registry login (GHCR_USERNAME, GHCR_PULL_TOKEN)
#   trips-local, notifications-local, accounts-local
#                                   provider keys and switches, the same keys as local-secrets.sh
#   media-local                     the HMAC key of the service account carsharing-media (GCP_MEDIA_HMAC_*)
#   frontend-gcp, staff-gcp         the web apps' Auth.js secret and Keycloak client secrets (existingSecret)
#   keycloak-admin                  Keycloak's admin password (GCP_KEYCLOAK_ADMIN_PASSWORD, first start only)
set -eu
cd "$(dirname "$0")/.."
BACKEND_DIR=${BACKEND_DIR:-$(pwd)/../peer-2-peer-car-sharing}
ENV_FILE=${1:-$BACKEND_DIR/.env.local}
CTX=${KUBE_CONTEXT:-gke-carsharing}
NS=carsharing
OUT=environments/gcp/sealed-secrets
KUBESEAL=${KUBESEAL:-kubeseal}
[ -f "$ENV_FILE" ] || { echo "no $ENV_FILE"; exit 1; }

value() { grep -E "^$1=" "$ENV_FILE" | tail -1 | cut -d= -f2- | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//; s/^"//; s/"$//'; }
need() { v=$(value "$1"); [ -n "$v" ] || { echo "$1 is not set in $ENV_FILE" >&2; exit 1; }; printf '%s' "$v"; }

# name, then KEY=ENVNAME pairs (KEY in the Secret, ENVNAME in .env.local); empty values are left out
seal() {
  name=$1; shift
  tmp=$(mktemp)
  for pair in "$@"; do
    key=${pair%%=*}; src=${pair#*=}
    v=$(value "$src")
    [ -n "$v" ] && printf '%s=%s\n' "$key" "$v" >> "$tmp"
  done
  kubectl --context "$CTX" -n "$NS" create secret generic "$name" --from-env-file="$tmp" --dry-run=client -o yaml \
    | "$KUBESEAL" --context "$CTX" --format yaml > "$OUT/$name.yaml"
  rm -f "$tmp"
  echo "$OUT/$name.yaml: $(sed -n '/encryptedData:/,/template:/p' "$OUT/$name.yaml" | grep -c '^    ') keys"
}

seal trips-local PAYMENTS_GATEWAY=PAYMENTS_GATEWAY BALANCES_PAYOUT_COUNTRY=BALANCES_PAYOUT_COUNTRY \
  STRIPE_SECRET_KEY=STRIPE_SECRET_KEY STRIPE_WEBHOOK_SECRET=GCP_STRIPE_WEBHOOK_SECRET \
  STRIPE_ACCOUNTS_WEBHOOK_SECRET=GCP_STRIPE_ACCOUNTS_WEBHOOK_SECRET
seal notifications-local NOTIFICATIONS_SMS_PROVIDER=NOTIFICATIONS_SMS_PROVIDER TWILIO_SMS_FROM=TWILIO_SMS_FROM \
  TWILIO_MESSAGING_SERVICE_SID=TWILIO_MESSAGING_SERVICE_SID TWILIO_ACCOUNT_SID=TWILIO_ACCOUNT_SID \
  TWILIO_AUTH_TOKEN=TWILIO_AUTH_TOKEN
seal accounts-local PHONE_VERIFICATION_PROVIDER=PHONE_VERIFICATION_PROVIDER TWILIO_ACCOUNT_SID=TWILIO_ACCOUNT_SID \
  TWILIO_AUTH_TOKEN=TWILIO_AUTH_TOKEN TWILIO_VERIFY_SERVICE_SID=TWILIO_VERIFY_SERVICE_SID
seal media-local MEDIA_S3_ACCESS_KEY_ID=GCP_MEDIA_HMAC_ACCESS_ID MEDIA_S3_SECRET_ACCESS_KEY=GCP_MEDIA_HMAC_SECRET
seal keycloak-admin password=GCP_KEYCLOAK_ADMIN_PASSWORD

# The web apps: Auth.js's secret is this cluster's own; the client secrets are the realm files' (deploy/compose)
tmpenv=$(mktemp)
cat "$ENV_FILE" > "$tmpenv"
printf 'RENTERS_WEB=renters-web-dev-secret\nHOSTS_WEB=hosts-web-dev-secret\nSTAFF_WEB=staff-web-dev-secret\n' >> "$tmpenv"
ORIG_ENV_FILE=$ENV_FILE; ENV_FILE=$tmpenv
seal frontend-gcp AUTH_SECRET=GCP_FRONTEND_AUTH_SECRET KEYCLOAK_RENTERS_CLIENT_SECRET=RENTERS_WEB \
  KEYCLOAK_HOSTS_CLIENT_SECRET=HOSTS_WEB
seal staff-gcp AUTH_SECRET=GCP_STAFF_AUTH_SECRET KEYCLOAK_STAFF_CLIENT_SECRET=STAFF_WEB
rm -f "$tmpenv"; ENV_FILE=$ORIG_ENV_FILE

# The registry login, a docker-registry Secret
user=$(need GHCR_USERNAME); token=$(need GHCR_PULL_TOKEN)
kubectl --context "$CTX" -n "$NS" create secret docker-registry ghcr-pull --docker-server=ghcr.io \
  --docker-username="$user" --docker-password="$token" --dry-run=client -o yaml \
  | "$KUBESEAL" --context "$CTX" --format yaml > "$OUT/ghcr-pull.yaml"
echo "$OUT/ghcr-pull.yaml: the login to ghcr.io as $user"
