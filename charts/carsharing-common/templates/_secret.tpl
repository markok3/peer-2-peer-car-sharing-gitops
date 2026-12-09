{{/*
A deployable's own secrets (migration step 12): its database user and password, its client secret in the Keycloak
realm "services", provider keys. Rendered from .Values.secrets into the Secret "<name>-secrets", which the Deployment
reads after the platform's shared Secret, so a key here wins. Locally the values are the development ones from
deploy/compose; in production .Values.secrets stays empty and the Secret is made outside Helm (existingSecret), by
hand, Sealed Secrets or External Secrets.
*/}}
{{- define "carsharing.secretName" -}}
{{- .Values.existingSecret | default (printf "%s-secrets" .Values.name) -}}
{{- end -}}

{{- define "carsharing.secret" -}}
{{- if and .Values.secrets (not .Values.existingSecret) }}
apiVersion: v1
kind: Secret
metadata:
  name: {{ include "carsharing.secretName" . }}
  labels:
    {{- include "carsharing.labels" . | nindent 4 }}
type: Opaque
stringData:
  {{- range $key, $value := .Values.secrets }}
  {{ $key }}: {{ $value | quote }}
  {{- end }}
{{- end }}
{{- end -}}
