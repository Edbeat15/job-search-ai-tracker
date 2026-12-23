#!/usr/bin/env bash
set -Eeuo pipefail

OVERRIDE_ENV="/home/edbeat15/KVM/k8s-job-search-ai-tracker/local-overrides/batch.env"
[[ -f "${OVERRIDE_ENV}" ]] && source "${OVERRIDE_ENV}"

NAMESPACE="${K8S_NAMESPACE:-job-tracker}"
CRONJOB="${K8S_CRONJOB:-job-search-tracker}"
MAX_AGE_SECONDS="${MAX_AGE_SECONDS:-86400}"
FORCE_RUN="${FORCE_RUN:-0}"
STATE_FILE="${STATE_FILE:-/var/lib/job-tracker/last_success_epoch}"
PROM_FILE="${PROM_FILE:-/var/lib/node_exporter/textfile_collector/job_tracker.prom}"
LOCK_FILE="${LOCK_FILE:-/run/user/${UID}/job-tracker-k8s.lock}"
OLLAMA_CTL="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/ollama_ctl.sh"

exec 9>"${LOCK_FILE}"
flock -n 9 || { echo "Otra ejecución en curso; se omite."; exit 0; }

START_EPOCH="$(date +%s)"
JOB_NAME="${CRONJOB}-run-${START_EPOCH}"
RC=0

write_metrics() {
  local status="$1" dur="$2" last_ok="$3"
  [[ -d "$(dirname "${PROM_FILE}")" ]] || return 0
  {
    echo "# HELP job_tracker_last_success_timestamp_seconds Unix epoch of last successful batch run."
    echo "# TYPE job_tracker_last_success_timestamp_seconds gauge"
    echo "job_tracker_last_success_timestamp_seconds ${last_ok}"
    echo "# HELP job_tracker_last_duration_seconds Duration of the last batch run in seconds."
    echo "# TYPE job_tracker_last_duration_seconds gauge"
    echo "job_tracker_last_duration_seconds ${dur}"
    echo "# HELP job_tracker_last_status Status of the last batch run (1=ok, 0=error)."
    echo "# TYPE job_tracker_last_status gauge"
    echo "job_tracker_last_status ${status}"
  } > "${PROM_FILE}.tmp" && mv "${PROM_FILE}.tmp" "${PROM_FILE}"
}

cleanup() {
  local end_epoch dur last_ok
  end_epoch="$(date +%s)"
  dur=$((end_epoch - START_EPOCH))
  "${OLLAMA_CTL}" stop-if-started || true
  last_ok="$(cat "${STATE_FILE}" 2>/dev/null || echo 0)"
  if [[ "${RC}" -eq 0 ]]; then
    write_metrics 1 "${dur}" "${end_epoch}"
  else
    write_metrics 0 "${dur}" "${last_ok}"
  fi
}
trap cleanup EXIT

last_ok="$(cat "${STATE_FILE}" 2>/dev/null || echo 0)"
age=$((START_EPOCH - last_ok))

if [[ "${FORCE_RUN}" -ne 1 && "${last_ok}" -gt 0 && "${age}" -le "${MAX_AGE_SECONDS}" ]]; then
  echo "Sin catch-up necesario (edad=${age}s <= ${MAX_AGE_SECONDS}s)."
  exit 0
fi

"${OLLAMA_CTL}" ensure-up
kubectl create job --namespace "${NAMESPACE}" --from="cronjob/${CRONJOB}" "${JOB_NAME}"
if ! kubectl wait --namespace "${NAMESPACE}" --for=condition=complete --timeout=2h "job/${JOB_NAME}"; then
  RC=1
  exit 1
fi

mkdir -p "$(dirname "${STATE_FILE}")"
date +%s > "${STATE_FILE}"
