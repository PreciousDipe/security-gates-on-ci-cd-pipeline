{{/*
Reusable snippets. A template calls one with:  {{ include "shop.<name>" <context> }}
*/}}

{{/* Labels on every object: who made it (Helm), which release, which chart version. */}}
{{- define "shop.labels" -}}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/instance: {{ .Release.Name }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
{{- end }}

{{/* Labels for one component. Usage: include "shop.componentLabels" (dict "name" "frontend" "partOf" "app" "tier" "frontend" "ctx" $) */}}
{{- define "shop.componentLabels" -}}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/part-of: {{ .partOf }}
tier: {{ .tier }}
{{ include "shop.labels" .ctx }}
{{- end }}

{{/* Pod security context. Usage: include "shop.podSecurity" (dict "uid" 1001 "gid" 1001 "fsGroup" 0) */}}
{{- define "shop.podSecurity" -}}
runAsNonRoot: true
runAsUser: {{ .uid }}
runAsGroup: {{ .gid }}
{{- if .fsGroup }}
fsGroup: {{ .fsGroup }}
{{- end }}
seccompProfile:
  type: RuntimeDefault
{{- end }}

{{/* Container security context. Pass true for a read-only root filesystem. */}}
{{- define "shop.containerSecurity" -}}
allowPrivilegeEscalation: false
{{- if . }}
readOnlyRootFilesystem: true
{{- end }}
capabilities:
  drop:
    - ALL
{{- end }}

{{/* Prefer one replica per node. Usage: include "shop.antiAffinity" "frontend" */}}
{{- define "shop.antiAffinity" -}}
podAntiAffinity:
  preferredDuringSchedulingIgnoredDuringExecution:
    - weight: 100
      podAffinityTerm:
        topologyKey: kubernetes.io/hostname
        labelSelector:
          matchLabels:
            app.kubernetes.io/name: {{ . }}
{{- end }}

{{/* Rolling update: one extra pod at a time, never below the desired count. */}}
{{- define "shop.rollingUpdate" -}}
type: RollingUpdate
rollingUpdate:
  maxSurge: 1
  maxUnavailable: 0
{{- end }}

{{/* HPA behaviour shared by every autoscaler. */}}
{{- define "shop.hpaBehavior" -}}
scaleUp:
  stabilizationWindowSeconds: 0
  policies:
    - type: Pods
      value: {{ .Values.hpaBehavior.scaleUpPods }}
      periodSeconds: {{ .Values.hpaBehavior.scaleUpPeriodSeconds }}
scaleDown:
  stabilizationWindowSeconds: {{ .Values.hpaBehavior.scaleDownStabilizationSeconds }}
  policies:
    - type: Pods
      value: {{ .Values.hpaBehavior.scaleDownPods }}
      periodSeconds: {{ .Values.hpaBehavior.scaleDownPeriodSeconds }}
{{- end }}

{{/* Service image. Usage: include "shop.appImage" (dict "repository" "product-service" "tag" "abc123" "ctx" $) */}}
{{- define "shop.appImage" -}}
{{- $registry := required "images.registry is required (set by the pipeline)" .ctx.Values.images.registry -}}
{{ printf "%s/%s:%s" (trimSuffix "/" $registry) .repository .tag }}
{{- end }}

{{/* Release tracks as a JSON list: always "stable", plus "canary" while canary.canaryTag is set. */}}
{{- define "shop.tracks" -}}
{{- $tracks := list (dict "track" "stable" "suffix" "" "tag" .Values.version) -}}
{{- if .Values.canary.canaryTag -}}
{{- $tracks = append $tracks (dict "track" "canary" "suffix" "-canary" "tag" .Values.canary.canaryTag) -}}
{{- end -}}
{{- toJson $tracks -}}
{{- end }}

{{/* Fails the render on an invalid release state. */}}
{{- define "shop.checkRelease" -}}
{{- if not .Values.version }}{{ fail "version is required (set by the deploy workflow)" }}{{ end }}
{{- $w := int .Values.canary.weight }}
{{- if or (lt $w 0) (gt $w 100) }}{{ fail "canary.weight must be between 0 and 100" }}{{ end }}
{{- end }}

{{/* HTTPRoute backends for one service: stable gets (100 - weight), canary gets weight. */}}
{{- define "shop.weightedBackends" -}}
{{- $w := int .ctx.Values.canary.weight -}}
- name: {{ .name }}-svc
  port: {{ .ctx.Values.backend.port }}
  weight: {{ if .ctx.Values.canary.canaryTag }}{{ sub 100 $w }}{{ else }}100{{ end }}
{{- if .ctx.Values.canary.canaryTag }}
- name: {{ .name }}-canary
  port: {{ .ctx.Values.backend.port }}
  weight: {{ $w }}
{{- end }}
{{- end }}

{{/* PGUSER / PGPASSWORD env entries from the Secret. */}}
{{- define "shop.dbEnv" -}}
- name: PGUSER
  valueFrom:
    secretKeyRef:
      name: {{ .Values.secrets.name }}
      key: POSTGRES_USER
- name: PGPASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ .Values.secrets.name }}
      key: POSTGRES_PASSWORD
{{- end }}

{{/* Full DNS names of the data tier. */}}
{{- define "shop.postgresHost" -}}
postgres-svc.{{ .Release.Namespace }}.svc.cluster.local
{{- end }}
{{- define "shop.redisHost" -}}
redis-svc.{{ .Release.Namespace }}.svc.cluster.local
{{- end }}

{{/*
Checksum of the backend configuration. It goes into the pod template as an
annotation, so changing a value and running "helm upgrade" rolls the pods
automatically (environment variables are only read when a pod starts).
*/}}
{{- define "shop.backendChecksum" -}}
checksum/config: {{ include (print .Template.BasePath "/backend/configmap.yaml") . | sha256sum }}
checksum/secret: {{ include (print .Template.BasePath "/secrets.yaml") . | sha256sum }}
{{- end }}

{{/* Gateway hostname: <namespace>.<gateway.domain>, e.g. dev.microservice-shop.preciousdipe.name.ng */}}
{{- define "shop.gatewayHost" -}}
{{- printf "%s.%s" .Release.Namespace (required "gateway.domain is required" .Values.gateway.domain) }}
{{- end }}

{{/* Ingress peer: the shared Gateway's nginx pods in the platform's gateway namespace */}}
{{- define "shop.gatewayPeer" -}}
- namespaceSelector:
    matchLabels:
      kubernetes.io/metadata.name: {{ .Values.gateway.namespace }}
  podSelector:
    matchLabels:
      gateway.networking.k8s.io/gateway-name: {{ .Values.gateway.name }}
{{- end }}
