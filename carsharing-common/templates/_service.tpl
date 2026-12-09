{{/* A ClusterIP Service in front of a deployable; the Ingress (platform chart) is the only way in from outside. */}}
{{- define "carsharing.service" -}}
apiVersion: v1
kind: Service
metadata:
  name: {{ .Values.name }}
  labels:
    {{- include "carsharing.labels" . | nindent 4 }}
spec:
  type: ClusterIP
  selector:
    {{- include "carsharing.selectorLabels" . | nindent 4 }}
  ports:
    - name: http
      port: {{ .Values.containerPort }}
      targetPort: http
{{- end -}}
