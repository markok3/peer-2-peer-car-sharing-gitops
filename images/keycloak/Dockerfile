# Keycloak with the car sharing login theme built in (step 12 v9): a cluster without the jar on its node (GKE) runs this
# image (keycloak.image in environments/gcp/values.yaml). The jar is built in the frontend repository
# (keycloak-theme/, npm run build-keycloak-theme), which is this build's context:
#   docker build -f images/keycloak/Dockerfile -t europe-west1-docker.pkg.dev/p2p-carsharing-1213/carsharing/carsharing-keycloak:26.8-theme1 \
#     ../peer-2-peer-car-sharing-frontend/keycloak-theme/dist_keycloak
# A new theme build is a new tag (theme2, ...) here and in the values.
FROM quay.io/keycloak/keycloak:26.8
COPY carsharing-keycloak-theme.jar /opt/keycloak/providers/carsharing-keycloak-theme.jar