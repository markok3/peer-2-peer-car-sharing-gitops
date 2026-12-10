{{/*
More than one pod of a deployable (step 12 v9, the GKE cluster): spread over the nodes, an HPA, a PodDisruptionBudget.
All three are off unless the environment asks for them, so a local one-node cluster renders what it did before.
  global.topologySpread: true    every deployable's pods go to different nodes where they can (ScheduleAnyway: one
                                 node left still runs them all)
  autoscaling.enabled: true      an HPA on CPU (minReplicas .. maxReplicas, targetCPUUtilizationPercentage); the
                                 Deployment then leaves out replicas, so Argo CD and the HPA don't fight over it
  replicaCount > 1 or autoscaling.enabled
                                 a PodDisruptionBudget (minAvailable 1): a node upgrade or scale-down drains one pod
                                 at a time
*/}}
{{- define "carsharing.topologySpread" -}}
{{- if (.Values.global).topologySpread }}
topologySpreadConstraints:
  - maxSkew: 1
    topologyKey: kubernetes.io/hostname
    whenUnsatisfiable: ScheduleAnyway
    labelSelector:
      matchLabels:
        {{- include "carsharing.selectorLabels" . | nindent 8 }}
{{- end }}
{{- end -}}

{{- define "carsharing.hpa" -}}
{{- with .Values.autoscaling }}
{{- if .enabled }}
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata:
  name: {{ $.Values.name }}
  labels:
    {{- include "carsharing.labels" $ | nindent 4 }}
spec:
  scaleTargetRef:
    apiVersion: apps/v1
    kind: Deployment
    name: {{ $.Values.name }}
  minReplicas: {{ .minReplicas | default 2 }}
  maxReplicas: {{ .maxReplicas | default 4 }}
  metrics:
    - type: Resource
      resource:
        name: cpu
        target:
          type: Utilization
          averageUtilization: {{ .targetCPUUtilizationPercentage | default 70 }}
  behavior:
    scaleDown:
      # A JVM takes a minute or two to start: don't give a pod back the moment a burst is over
      stabilizationWindowSeconds: 300
{{- end }}
{{- end }}
{{- end -}}

{{- define "carsharing.pdb" -}}
{{- if or (gt (int .Values.replicaCount) 1) (.Values.autoscaling).enabled }}
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: {{ .Values.name }}
  labels:
    {{- include "carsharing.labels" . | nindent 4 }}
spec:
  minAvailable: 1
  selector:
    matchLabels:
      {{- include "carsharing.selectorLabels" . | nindent 6 }}
{{- end }}
{{- end -}}
