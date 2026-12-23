#!/usr/bin/env bash
set -Eeuo pipefail

CONTAINER="${OLLAMA_CONTAINER:-ollama-aislado}"
HEALTH_URL="${OLLAMA_HEALTH_URL:-http://127.0.0.1:11434/api/tags}"
TIMEOUT="${OLLAMA_START_TIMEOUT:-120}"
STATE_FILE="${OLLAMA_STATE_FILE:-/run/user/${UID}/ollama-aislado.started_by_tracker}"

cmd="${1:-status}"

case "${cmd}" in
  ensure-up)
    docker inspect "${CONTAINER}" >/dev/null 2>&1
    if [[ "$(docker inspect -f '{{.State.Running}}' "${CONTAINER}")" != "true" ]]; then
      docker start "${CONTAINER}" >/dev/null
      mkdir -p "$(dirname "${STATE_FILE}")"
      : > "${STATE_FILE}"
    fi
    for _ in $(seq 1 "${TIMEOUT}"); do
      if curl -fsS --max-time 2 "${HEALTH_URL}" >/dev/null 2>&1; then
        exit 0
      fi
      sleep 1
    done
    echo "ERROR: ${CONTAINER} no respondió en ${HEALTH_URL}" >&2
    exit 1
    ;;
  stop-if-started)
    if [[ -f "${STATE_FILE}" ]]; then
      docker stop "${CONTAINER}" >/dev/null 2>&1 || true
      rm -f "${STATE_FILE}"
    fi
    ;;
  status)
    docker ps -a --filter "name=${CONTAINER}" --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
    ;;
  *)
    echo "Uso: $0 {ensure-up|stop-if-started|status}" >&2
    exit 2
    ;;
esac
