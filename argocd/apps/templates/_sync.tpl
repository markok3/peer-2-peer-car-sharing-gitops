{{/* Manual sync unless autoSync; never prune. serverSideApply for charts with big CRDs (kube-prometheus-stack). */}}
{{- define "carsharing-apps.syncPolicy" -}}
syncPolicy:
  {{- if .Values.autoSync }}
  automated:
    prune: false
    selfHeal: true
  {{- end }}
  syncOptions:
    - CreateNamespace=true
    {{- if .serverSideApply }}
    - ServerSideApply=true
    {{- end }}
{{- end -}}
