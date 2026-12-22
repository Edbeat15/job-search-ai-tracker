# Observability (Prometheus + Grafana)

## Why Prometheus, Grafana, and Ollama stay outside the cluster
- **Resource isolation:** Keep long-lived monitoring and LLM inference (`ollama-aislado`) out of `kind` so batch `CronJob` runs do not contend with cluster control-plane memory.
- **No `docker.sock` in Pods:** Host-level scripts control `ollama-aislado` and write textfile metrics (`job_tracker_last_success_timestamp_seconds`, `job_tracker_last_duration_seconds`, `job_tracker_last_status`).
- **Container networking:** Connect `grafana` and `prometheus-homelab` to a shared Docker network (`observability-net`) and point the Prometheus datasource to `http://prometheus-homelab:9090` (`uid: prom-homelab`).

## Alert Rule (>25h)
- File: `provisioning/alerting/job-tracker-alert.yaml`
- Expression: `(time() - job_tracker_last_success_timestamp_seconds) > 90000` (`for: 15m`, `severity: warning`).

## Dashboard Import
- File: `dashboards/job-tracker-k8s-v2.json`
- Import via Grafana API (`POST /api/dashboards/db`) or mount under provisioning.
