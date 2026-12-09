{{/*
Labels on everything a carsharing chart renders. "app" is the selector; the app.kubernetes.io ones are for humans
and tools.
*/}}
{{- define "carsharing.selectorLabels" -}}
app: {{ .Values.name }}
{{- end -}}

{{- define "carsharing.labels" -}}
{{ include "carsharing.selectorLabels" . }}
app.kubernetes.io/name: {{ .Values.name }}
app.kubernetes.io/part-of: carsharing
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
{{- end -}}
