{{/*
A Spring Boot deployable. Its configuration comes from three places, later ones winning:
  1. the platform's shared ConfigMap and Secret (global.configMapName, global.secretName): where Postgres, Kafka,
     Keycloak, S3 and the OTLP collector are (global.otel, step 12 v8; a deployable opts out with otelEnabled: false);
  2. the deployable's own Secret (.Values.secrets or .Values.existingSecret, _secret.tpl): database user, client
     secrets, provider keys (step 12), then the optional "<name>-local" Secret (your keys on a local cluster, v4);
  3. .Values.env: this deployable's own settings (port, database name, the other services' URLs);
  nothing else: no Config Server (D14).
Probes are Spring Boot's actuator health groups (management.endpoint.health.probes.enabled=true).
*/}}
{{- define "carsharing.deployment" -}}
{{- if not .Values.global }}
{{- fail (printf "%s: .Values.global is not set. Install it with the environment's values file (environments/local/values.yaml)." .Chart.Name) }}
{{- end }}
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ .Values.name }}
  labels:
    {{- include "carsharing.labels" . | nindent 4 }}
spec:
  {{- if not (.Values.autoscaling).enabled }}
  replicas: {{ .Values.replicaCount }}
  {{- end }}
  # longer than the startup probe allows (10 minutes), so a slow first start is not reported as a failed rollout
  progressDeadlineSeconds: {{ .Values.progressDeadlineSeconds | default 900 }}
  {{- with .Values.strategy }}
  strategy:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  selector:
    matchLabels:
      {{- include "carsharing.selectorLabels" . | nindent 6 }}
  template:
    metadata:
      labels:
        {{- include "carsharing.labels" . | nindent 8 }}
    spec:
      # No <SERVICE>_PORT=tcp://... variables from Kubernetes: REDIS_PORT, KAFKA_PORT and the like are settings here.
      enableServiceLinks: false
      {{- include "carsharing.imagePullSecrets" . | nindent 6 }}
      {{- include "carsharing.topologySpread" . | nindent 6 }}
      containers:
        - name: {{ .Values.name }}
          image: {{ include "carsharing.image" . | quote }}
          imagePullPolicy: {{ .Values.image.pullPolicy | default .Values.global.imagePullPolicy }}
          ports:
            - name: http
              containerPort: {{ .Values.containerPort }}
          envFrom:
            - configMapRef:
                name: {{ .Values.global.configMapName }}
            - secretRef:
                name: {{ .Values.global.secretName }}
                optional: true
            {{- if or .Values.secrets .Values.existingSecret }}
            - secretRef:
                name: {{ include "carsharing.secretName" . }}
            {{- end }}
            # Your own provider keys and switches on a local cluster (step 12 v4): written by
            # `scripts/local-secrets.sh --apply` with kubectl, never by Helm or Argo CD, so a sync from Git keeps them.
            - secretRef:
                name: {{ .Values.name }}-local
                optional: true
          env:
            - name: SERVER_PORT
              value: {{ .Values.containerPort | quote }}
            # Heap share of the container's memory limit. The rest is for what the JVM needs outside the heap
            # (metaspace, code cache, threads, Netty and Kafka buffers, native libraries such as libwebp): at 75 % a
            # busy service went over its limit and was OOM-killed.
            - name: JAVA_TOOL_OPTIONS
              value: "-XX:MaxRAMPercentage={{ (.Values.jvm).maxRamPercentage | default 60 }}"
            {{- if and (hasKey .Values "otelEnabled") (not .Values.otelEnabled) }}
            # This deployable keeps its traces and logs to itself (otelEnabled: false, as in the course), whatever the
            # environment's global.otel.enabled says in the shared ConfigMap (step 12 v8)
            - name: OTLP_EXPORT_ENABLED
              value: "false"
            {{- end }}
            {{- range $key, $value := .Values.env }}
            - name: {{ $key }}
              value: {{ $value | quote }}
            {{- end }}
          resources:
            {{- toYaml .Values.resources | nindent 12 }}
          startupProbe:
            httpGet:
              path: /actuator/health/readiness
              port: http
            periodSeconds: 5
            failureThreshold: {{ .Values.startupProbe.failureThreshold }}
          readinessProbe:
            httpGet:
              path: /actuator/health/readiness
              port: http
            periodSeconds: 10
          livenessProbe:
            httpGet:
              path: /actuator/health/liveness
              port: http
            periodSeconds: 15
{{- end -}}
