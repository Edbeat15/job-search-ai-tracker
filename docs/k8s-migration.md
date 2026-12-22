# Migrating from v1 (`systemd` + Docker) to v2 (Kubernetes)

This guide covers upgrading an existing **Job Search AI Tracker v1** installation to **v2** under `k8s-job-search-ai-tracker/` while preserving v1 history and state.

## Before You Start

- **Preserve v1 history:** Keep `main` or a `v1.0-systemd` tag as historical reference before merging v2 changes.
- **Verify script contract:** `script/procesar_job_emails.py` reads `BASE_DIR`, `OLLAMA_URL`, and `OLLAMA_MODEL`, and accepts `--no-open` (it does **not** accept `--input` or `--output-dir`).
- **Keep secrets out of Git:** Do not commit `config/local.sh`, `rclone.conf`, `data/*`, or `reportes/reporte.html`.

## Step 1 — Back Up v1 State & Overrides

```bash
BACKUP_DIR="${HOME}/job-tracker-v1-backup-$(date +%Y%m%d)"
mkdir -p "${BACKUP_DIR}"
cp -a data/classified_jobs.json data/processing_state.json \
      data/user_actions.json data/manual_overrides.json \
      reportes/reporte.html "${BACKUP_DIR}/" 2>/dev/null || true
```

## Step 2 — Provision v2 Cluster Resources & `rclone` Secret

```bash
kubectl apply -f k8s-job-search-ai-tracker/manifests/00-namespace-storage.yaml
kubectl create secret generic rclone-config \
  --namespace job-tracker \
  --from-file=rclone.conf="${HOME}/.config/rclone/rclone.conf" \
  --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -f k8s-job-search-ai-tracker/manifests/05-ollama-external.yaml
kubectl apply -f k8s-job-search-ai-tracker/manifests/10-cronjob.yaml
```

Seed the `job-tracker-workspace` PVC with `processing_state.json`, `classified_jobs.json`, `user_actions.json`, and `manual_overrides.json` from `${BACKUP_DIR}` so incremental processing and manual edits carry over without reclassifying already-seen threads.

## Step 3 — Enable Catch-Up & Disable v1 Timer

1. Validate a manual/forced v2 run (`Complete 1/1`) and confirm external Ollama is stopped after completion.
2. Disable the v1 user timer (`Persistent=false`) so it does not collide with the `CronJob`:
   ```bash
   systemctl --user disable --now job-tracker.timer
   systemctl --user list-timers --all | grep -i job-tracker || true
   ```
3. Enable your v2 host catch-up timer (`Persistent=true`) calling `run_k8s_batch_with_catchup.sh catchup`.

## Step 4 — Wire External Prometheus & Grafana

- Keep Grafana and Prometheus outside the cluster.
- Confirm scrape coverage for `job_tracker_last_success_timestamp_seconds`, `job_tracker_last_duration_seconds`, and `job_tracker_last_status`.
- Configure the `> 25h` alert (`(time() - job_tracker_last_success_timestamp_seconds) > 90000`, `for: 15m`, `warning`).

## Step 5 — Interactive Edits After Migration

When you need to mark follow-ups done, dismiss pending items, or consolidate companies/roles, run `--serve` on `127.0.0.1:8765` against your synced local `data/` and `reportes/` files before the next scheduled batch.