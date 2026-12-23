# Job Search AI Tracker v2 (Kubernetes)

A Kubernetes-based batch architecture for **Job Search AI Tracker**, keeping incremental Gmail/Sheets ingestion and LLM-assisted classification while decoupling scheduled execution, state persistence, catch-up recovery, and observability into cloud-native primitives.

> **v1 compatibility:** The original `systemd` user-timer + Docker workflow remains documented in the root [README.md](../README.md) and [docs/systemd-timer.md](../docs/systemd-timer.md) (`Persistent=false`, `flock` on `data/.job_tracker.lock`). For v1 → v2 upgrade details, see [docs/k8s-migration.md](../docs/k8s-migration.md).

## 🎯 Why Migrate from v1 to v2

- **Declarative batch semantics:** `CronJob` with `concurrencyPolicy: Forbid`, `startingDeadlineSeconds`, and `timeZone: America/Mexico_City` replaces ad-hoc host scheduling.
- **Safer credential handling:** `rclone` consumes a read-only Kubernetes `Secret` copied to a writable `/tmp` path inside an `initContainer` before exporting the spreadsheet.
- **Explicit resource boundaries:** CPU/memory requests and limits isolate `tracker-batch` runs, while `PVC` storage separates `data/` and `reportes/` from container layers.
- **Catch-up resilience:** A host-side `systemd` user timer (`Persistent=true`) checks `last_success_epoch` and triggers an idempotent `Job` when a scheduled window is missed.
- **First-class observability:** Exposes `job_tracker_last_success_timestamp_seconds`, `job_tracker_last_duration_seconds`, and `job_tracker_last_status` for Prometheus/Grafana alerting (`> 25h`).

## 🧠 Why Ollama and Grafana Stay Outside the Cluster

| Component | Placement | Rationale | Trade-off |
|---|---|---|---|
| **Ollama (`ollama-aislado`)** | External to cluster (host-controlled) | Avoids mounting `/var/run/docker.sock` inside Pods, preserves GPU/model cache across cluster recreations, and lets host automation start/stop inference on demand (`ensure-up`, `stop-if-started`, `status`). | Requires a Kubernetes `Service` + `Endpoints` (or external DNS/IP) pointing to the host API. |
| **Grafana & Prometheus / Exporters** | External to cluster | Keeps monitoring independent of ephemeral `kind`/test cluster lifecycles and centralizes host + batch alerts in one place. | Requires scrape reachability from the external Prometheus instance to the textfile/exporter endpoint. | External to cluster | Kept outside `kind` and out of automatic batch startup to avoid memory/GPU contention on the local host. | Managed independently on the host. |

## 🏗️ Architecture

```mermaid
flowchart TD
    A(["📧 Gmail (Job/Analyze)"]) --> B["⚙️ Google Apps Script"]
    B --> C[("📊 Google Sheets (Job2026)")]
    C --> D["🔐 rclone initContainer (Secret -> /tmp)"]
    D --> E["📦 PVC: data/ & reportes/"]
    E --> F["☸️ CronJob: tracker-batch (--no-open)"]
    F <--> G["🧠 External Ollama API (on-demand)"]
    F --> H["📄 Metrics (job_tracker.prom)"]
    H --> I["📈 External Prometheus & Grafana (>25h alert)"]
    J["⏱️ Host Catch-up Timer (Persistent=true)"] --> F
    E -. "Optional local sync" .-> K["🌐 Local --serve (127.0.0.1:8765)"]
```

### Runtime Contract (`script/procesar_job_emails.py`)

- Uses `BASE_DIR` (deriving `data/` and `reportes/`), `OLLAMA_URL` (default `http://localhost:11434/api/chat`), and `OLLAMA_MODEL` (default `granite-job`), with `OLLAMA_TIMEOUT = 600`.
- Batch runs in Kubernetes use `--no-open` (set in `docker/Dockerfile ENTRYPOINT`) and **never** `--serve`.
- Supported CLI flags: `--no-open`, `--serve`, `--port`, and `--reclassify-existing`. It does **not** accept `--input` or `--output-dir`.
- Expects the `Emails` worksheet tab with columns `Message_ID`, `Thread_ID`, `Date`, `From`, `To`, `Subject`, `Body`, `Snippet`, `Gmail_Link`, and `Retrieved_At`.
- Interactive edits to `user_actions.json` and `manual_overrides.json` still use `--serve` on `127.0.0.1:8765` against a local/synced workspace before the next batch.


## 📁 Project Structure
```text
k8s-job-search-ai-tracker/
├── README.md
├── docker/
│   └── Dockerfile
├── manifests/
│   ├── 00-namespace-storage.yaml
│   ├── 05-ollama-external.yaml
│   └── 10-cronjob.yaml
├── host-control/
│   ├── ollama_ctl.sh
│   └── run_k8s_batch_with_catchup.sh
└── observability/
    ├── README.md
    └── dashboards/
        └── job-tracker-k8s-v2.json
```


## ⚙️ Quick Start (Sanitized Manifests + Local Overrides)

Keep machine-specific values (rclone remote name, host LAN IP, `ollama_host_ip.txt`, batch.env, backup paths, and `rclone.conf`) **out of Git**—for example in an untracked local overrides directory—and apply them on top of the sanitized manifests:

```bash
# 1. Build and load image (example for kind)
docker build -f k8s-job-search-ai-tracker/docker/Dockerfile \
  -t job-search-ai-tracker:k8s-job-search-ai-tracker .
kind load docker-image job-search-ai-tracker:k8s-job-search-ai-tracker \
  --name k8s-job-search-ai-tracker

# 2. Create namespace, PVC, and Secret (never commit rclone.conf)
kubectl apply -f k8s-job-search-ai-tracker/manifests/00-namespace-storage.yaml
kubectl create secret generic rclone-config \
  --namespace job-tracker \
  --from-file=rclone.conf="${HOME}/.config/rclone/rclone.conf" \
  --dry-run=client -o yaml | kubectl apply -f -

# 3. Apply external Ollama endpoint & CronJob (replace placeholders via local overrides)
kubectl apply -f k8s-job-search-ai-tracker/manifests/05-ollama-external.yaml
kubectl apply -f k8s-job-search-ai-tracker/manifests/10-cronjob.yaml
```

## 📊 Observability & Late-Run Alert

- **Metrics:** `job_tracker_last_success_timestamp_seconds`, `job_tracker_last_duration_seconds`, `job_tracker_last_status`.
- **PromQL rule:** `(time() - job_tracker_last_success_timestamp_seconds) > 90000` (`for: 15m`, `severity: warning`).
- **Details:** see [observability/README.md](observability/README.md).

## 🔒 Privacy & Git Hygiene

Never commit `config/local.sh`, `rclone.conf`, `data/*.json`, `data/*.xlsx`, `reportes/reporte.html`, or local override files containing real IPs, remotes, or host paths.
