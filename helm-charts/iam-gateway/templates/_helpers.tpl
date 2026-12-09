{{/*
Expand the name of the chart.
*/}}
{{- define "iam-gateway.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
*/}}
{{- define "iam-gateway.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart label.
*/}}
{{- define "iam-gateway.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels.
*/}}
{{- define "iam-gateway.labels" -}}
helm.sh/chart: {{ include "iam-gateway.chart" . }}
{{ include "iam-gateway.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels.
*/}}
{{- define "iam-gateway.selectorLabels" -}}
app.kubernetes.io/name: {{ include "iam-gateway.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Build the full auth URI from host, port, and path.
*/}}
{{- define "iam-gateway.authUri" -}}
{{- $scheme := ternary "https" "http" .Values.extAuth.tls -}}
{{- printf "%s://%s:%d%s" $scheme .Values.extAuth.host (int .Values.extAuth.port) .Values.extAuth.path -}}
{{- end }}

{{/*
Lua filter script for envoy_on_request.
Iterates extAuth.headers: static entries set a fixed header value; fromHeader
entries forward a named client header and return 401 if it is absent.
*/}}
{{- define "iam-gateway.luaScript" -}}
local AUTH_CLUSTER   = "iam_cluster"
local AUTH_PATH      = {{ .Values.extAuth.path | quote }}
local AUTH_AUTHORITY = {{ .Values.extAuth.host | quote }}
local TIMEOUT_MS     = {{ .Values.extAuth.timeoutMs }}

function envoy_on_request(request_handle)
  local check_headers = {
    [":method"]    = "GET",
    [":path"]      = AUTH_PATH,
    [":authority"] = AUTH_AUTHORITY,
  }
{{- range .Values.extAuth.headers }}
{{- if and .fromHeader .value }}
  {{ fail (printf "extAuth.headers: entry %q has both fromHeader and value; use one" .name) }}
{{- end }}
{{- if and .stripPrefix (not .fromHeader) }}
  {{ fail (printf "extAuth.headers: entry %q has stripPrefix but no fromHeader" .name) }}
{{- end }}
{{- if not (or .fromHeader .value) }}
  {{ fail (printf "extAuth.headers: entry %q must have either value or fromHeader" .name) }}
{{- end }}
{{- if .fromHeader }}
  do
    local v = request_handle:headers():get({{ .fromHeader | quote }})
    if not v or v == "" then
      request_handle:respond({[":status"] = "401"}, "Unauthorized")
      return
    end
    {{- if .stripPrefix }}
    if v:sub(1, {{ len .stripPrefix }}) == {{ .stripPrefix | quote }} then
      v = v:sub({{ add 1 (len .stripPrefix) }})
    end
    if v == "" then
      request_handle:respond({[":status"] = "401"}, "Unauthorized")
      return
    end
    {{- end }}
    check_headers[{{ .name | quote }}] = v
  end
{{- else }}
  check_headers[{{ .name | quote }}] = {{ .value | quote }}
{{- end }}
{{- end }}
  local ok, response_headers = pcall(function()
    return request_handle:httpCall(AUTH_CLUSTER, check_headers, "", TIMEOUT_MS)
  end)
  if not ok or not response_headers then
    request_handle:respond({[":status"] = "503"}, "Service Unavailable")
    return
  end
  local status = response_headers[":status"]
  if status ~= "200" then
    request_handle:respond({[":status"] = "403"}, "Forbidden")
  end
end
{{- end }}
