#!/usr/bin/env bash
set -Eeuo pipefail

CONTAINER_NAME="${OLLAMA_CONTAINER_NAME:-ollama-aislado}"
HEALTH_URL="${OLLAMA_HEALTH_URL:-http://127.0.0.1:11434/api/tags}"
TIMEOUT_SECONDS="${OLLAMA_TIMEOUT_SECONDS:-120}"
ACTION="${1:-}"

case "${ACTION}" in
  start)
    if ! docker inspect "${CONTAINER_NAME}" >/dev/null 2>&1; then
      echo "ERROR: Contenedor ${CONTAINER_NAME} no existe." >&2
      exit 1
    fi
    running="$(docker inspect -f '{{.State.Running}}' "${CONTAINER_NAME}")"
    if [[ "${running}" != "true" ]]; then
      echo "Iniciando ${CONTAINER_NAME}..."
      docker start "${CONTAINER_NAME}" >/dev/null
    fi
    for _ in $(seq 1 "${TIMEOUT_SECONDS}"); do
      if curl -fsS --max-time 2 "${HEALTH_URL}" >/dev/null 2>&1; then
        echo "Ollama listo en ${HEALTH_URL}"
        exit 0
      fi
      sleep 1
    done
    echo "ERROR: Timeout esperando Ollama en ${HEALTH_URL}" >&2
    exit 1
    ;;
  stop)
    if docker ps --format '{{.Names}}' | grep -qx "${CONTAINER_NAME}"; then
      echo "Deteniendo ${CONTAINER_NAME}..."
      docker stop "${CONTAINER_NAME}" >/dev/null
    fi
    ;;
  status)
    docker inspect -f '{{.Name}} running={{.State.Running}}' "${CONTAINER_NAME}"
    ;;
  *)
    echo "Uso: $0 {start|stop|status}" >&2
    exit 2
    ;;
esac
