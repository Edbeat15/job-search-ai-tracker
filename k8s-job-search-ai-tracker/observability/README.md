# Observability (Prometheus + Grafana)

## Why Prometheus, Grafana, and Ollama Stay Outside the Cluster
- **Resource isolation:** Keep long-lived monitoring and LLM inference (`ollama-aislado`) out of `kind` so batch `CronJob` runs do not contend with cluster control-plane memory.
- **No `docker.sock` in Pods:** Host-level scripts control `ollama-aislado` and write textfile metrics (`job_tracker_last_success_timestamp_seconds`, `job_tracker_last_duration_seconds`, `job_tracker_last_status`).
- **Container networking:** Connect `grafana` and `prometheus-homelab` to a shared Docker network (`observability-net`) and point the Prometheus datasource to `http://prometheus-homelab:9090` (`uid: prom-homelab`).
- **Host textfile scraping:** Scrape `node_exporter` with `--collector.textfile.directory` enabled (for example, `node-exporter-homelab` reading `/var/lib/node_exporter/textfile_collector`).

## Alert Rule (>25h)
- Reference provisioning file: `provisioning/alerting/job-tracker-alert.yaml`
- Expression: `(time() - job_tracker_last_success_timestamp_seconds) > 90000` (`for: 15m`, `severity: warning`)
- Note: When Prometheus does not expose the Ruler API (`rulerApiEnabled: false`), create or verify the rule as a Grafana-managed alert rule (with a configured contact point) or mount provisioning files into the Grafana container.

## Dashboard Import
- File: `dashboards/job-tracker-k8s-v2.json`
- Import via Grafana API (`POST /api/dashboards/db`) using datasource UID `prom-homelab`.

## Quick Verification
```bash
grep -E '^job_tracker_' /var/lib/node_exporter/textfile_collector/job_tracker.prom
curl -fsS -G '[http://127.0.0.1:9090/api/v1/query](http://127.0.0.1:9090/api/v1/query)' \
  --data-urlencode 'query=job_tracker_last_success_timestamp_seconds' | jq '.data.result'
```
