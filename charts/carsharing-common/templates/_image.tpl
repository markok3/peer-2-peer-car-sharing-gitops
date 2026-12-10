{{/*
The container image (step 12 v7). The tag, first one set wins:
  1. the chart's own image.tag (a one-off override);
  2. global.imageTags.<name>: what CI deployed, written by the code repositories' release workflows into
     environments/<env>/images.yaml (<version>-<short commit>, for example 1.5.0-3f2a9c1);
  3. global.imageTag (latest: an image imported into the node by hand).
image.repository is the whole name in GitHub Container Registry (ghcr.io/markok3/carsharing-<name>).
*/}}
{{- define "carsharing.image" -}}
{{- $tags := .Values.global.imageTags | default (dict) -}}
{{- $tag := .Values.image.tag | default (get $tags .Values.name) | default .Values.global.imageTag -}}
{{- printf "%s:%s" .Values.image.repository $tag -}}
{{- end -}}

{{/*
Registry logins of the pod (global.imagePullSecrets, for example ghcr-pull). The Secrets themselves are made with
kubectl (scripts/local-secrets.sh --apply), never by Helm or Argo CD, so no token is in Git.
*/}}
{{- define "carsharing.imagePullSecrets" -}}
{{- with .Values.global.imagePullSecrets }}
imagePullSecrets:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}
