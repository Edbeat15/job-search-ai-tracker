#!/usr/bin/env bash
set -Eeuo pipefail

NAMESPACE="job-tracker"
CRONJOB="job-search-tracker"
PVC_NAME="job-tracker-workspace"
REPO_DIR="${REPO_DIR:-$HOME/path/to/job-search-ai-tracker}"
KVM_BACKUP_DIR="${KVM_BACKUP_DIR:-$HOME/path/to/backups}"
STATE_FILE="/var/lib/job-tracker/last_success_epoch"
METRICS_DIR="${METRICS_DIR:-/var/lib/node_exporter/textfile_collector}"
METRICS_FILE="${METRICS_DIR}/job_tracker.prom"
MAX_AGE_SECONDS="${MAX_AGE_SECONDS:-86400}"
MODE="${1:-catchup}" # catchup | force
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

mkdir -p /var/lib/job-tracker "${METRICS_DIR}" "${KVM_BACKUP_DIR}"

sync_pvc_to_host() {
  local holder="pvc-sync-${RANDOM}-$$"
  kubectl run -n "${NAMESPACE}" "${holder}" \
    --image=busybox:1.36 \
    --restart=Never \
    --overrides="{
      \"spec\": {
        \"containers\": [{
          \"name\": \"sync\",
          \"image\": \"busybox:1.36\",
          \"command\": [\"sh\", \"-c\", \"mkdir -p /workspace/data /workspace/reportes && sleep 300\"],
          \"volumeMounts\": [{\"name\": \"ws\", \"mountPath\": \"/workspace\"}]
        }],
        \"volumes\": [{\"name\": \"ws\", \"persistentVolumeClaim\": {\"claimName\": \"${PVC_NAME}\"}}]
      }
    }" >/dev/null

  kubectl wait -n "${NAMESPACE}" --for=condition=Ready "pod/${holder}" --timeout=60s >/dev/null

  # Respaldo previo en KVM antes de sobrescribir
  local ts
  ts="$(date +%Y%m%d-%H%M%S)"
  cp -a "${REPO_DIR}/data/classified_jobs.json" \
        "${REPO_DIR}/data/processing_state.json" \
        "${REPO_DIR}/data/user_actions.json" \
        "${REPO_DIR}/data/manual_overrides.json" \
        "${REPO_DIR}/reportes/reporte.html" \
        "${KVM_BACKUP_DIR}/" 2>/dev/null || true

  for f in classified_jobs.json processing_state.json user_actions.json manual_overrides.json; do
    if kubectl exec -n "${NAMESPACE}" "${holder}" -- test -f "/workspace/data/${f}" 2>/dev/null; then
      kubectl cp "${NAMESPACE}/${holder}:/workspace/data/${f}" "${REPO_DIR}/data/${f}"
    fi
  done

  if kubectl exec -n "${NAMESPACE}" "${holder}" -- test -f "/workspace/reportes/reporte.html" 2>/dev/null; then
    kubectl cp "${NAMESPACE}/${holder}:/workspace/reportes/reporte.html" "${REPO_DIR}/reportes/reporte.html"
  fi

  cp -a "${REPO_DIR}/reportes/reporte.html" "${KVM_BACKUP_DIR}/reporte-${ts}.html" 2>/dev/null || true
  kubectl delete pod -n "${NAMESPACE}" "${holder}" --force --grace-period=0 >/dev/null 2>&1 || true
}

now_epoch="$(date +%s)"
last_epoch=0
[[ -f "${STATE_FILE}" ]] && last_epoch="$(cat "${STATE_FILE}")"
age=$((now_epoch - last_epoch))

if [[ "${MODE}" != "force" ]] && (( age <= MAX_AGE_SECONDS )); then
  echo "Sin catch-up necesario (edad=${age}s <= ${MAX_AGE_SECONDS}s)."
  exit 0
fi

active_jobs="$(kubectl get jobs -n "${NAMESPACE}" -o jsonpath='{range .items[?(@.status.active==1)]}{.metadata.name}{"\n"}{end}' | grep -E "^${CRONJOB}-" || true)"
if [[ -n "${active_jobs}" ]]; then
  echo "Ya existe un Job activo (${active_jobs}); se omite."
  exit 0
fi

start_epoch="$(date +%s)"
job_name="${CRONJOB}-run-${start_epoch}"
status_val=0

cleanup() {
  "${SCRIPT_DIR}/ollama_ctl.sh" stop || true
  end_epoch="$(date +%s)"
  duration=$((end_epoch - start_epoch))

  if (( status_val == 1 )); then
    sync_pvc_to_host || echo "WARNING: Falló el sync de vuelta desde el PVC." >&2
    success_ts="${end_epoch}"
    echo "${success_ts}" > "${STATE_FILE}"
  else
    success_ts="${last_epoch}"
  fi

  cat > "${METRICS_FILE}.tmp" <<EOF
# HELP job_tracker_last_success_timestamp_seconds Unix epoch of last successful batch run.
# TYPE job_tracker_last_success_timestamp_seconds gauge
job_tracker_last_success_timestamp_seconds ${success_ts}
# HELP job_tracker_last_duration_seconds Duration of the last batch run in seconds.
# TYPE job_tracker_last_duration_seconds gauge
job_tracker_last_duration_seconds ${duration}
# HELP job_tracker_last_status Status of the last batch run (1=ok, 0=error).
# TYPE job_tracker_last_status gauge
job_tracker_last_status ${status_val}
EOF
  mv "${METRICS_FILE}.tmp" "${METRICS_FILE}"
}
trap cleanup EXIT

"${SCRIPT_DIR}/ollama_ctl.sh" start
kubectl create job --namespace "${NAMESPACE}" --from="cronjob/${CRONJOB}" "${job_name}"

if kubectl wait --namespace "${NAMESPACE}" --for=condition=complete --timeout=2h "job/${job_name}"; then
  status_val=1
  echo "Job ${job_name} completado correctamente."
else
  status_val=0
  echo "ERROR: Job ${job_name} falló o excedió el timeout." >&2
  exit 1
fi
