# Observability guide (Grafana · Prometheus · Loki · Tempo)

Central logs, metrics and traces for the lab. **Users:** read §1–§3 to log in and find data. **Developers / operators:** §4 shows how to make a service emit telemetry; §5–§7 cover deployment, configuration and troubleshooting.

**Related docs**

- [INSTALLATION_AND_CONFIGURATION_GUIDE.md](INSTALLATION_AND_CONFIGURATION_GUIDE.md) — `04-observability.yml`, roles **`observability`** and **`k8s_monitoring`**.
- [ansible/README.md](ansible/README.md) — playbook order, group vars.
- [BACKUP_AND_RESTORE.md](BACKUP_AND_RESTORE.md) — the observability VM is included in the nightly guest backups.

---

## 1. Architecture

```mermaid
flowchart LR
  subgraph k8s["Kubernetes cluster — namespace monitoring"]
    APPS["Apps (OTLP)"] --> RCV["alloy-receiver<br/>:4317 gRPC / :4318 HTTP"]
    PODS["Pod logs /var/log/pods"] --> LOGS["alloy-logs (DaemonSet)"]
    KSM["kube-state-metrics<br/>node-exporter<br/>kubelet / cAdvisor<br/>annotated pods / PodMonitors"] --> MET["alloy-metrics"]
    EV["Kubernetes events"] --> SING["alloy-singleton"]
  end

  subgraph vm["observability VM 192.168.1.91 (Docker Compose)"]
    PROM["Prometheus :9090"]
    LOKI["Loki :3100"]
    TEMPO["Tempo :4317/:4318"]
    GRAF["Grafana :3000"]
  end

  MET -- remote-write --> PROM
  RCV -- "OTLP metrics → remote-write" --> PROM
  LOGS -- push --> LOKI
  SING -- push --> LOKI
  RCV -- OTLP logs --> LOKI
  RCV -- OTLP traces --> TEMPO
  TEMPO -- "span metrics / service graph" --> PROM
  PROM & LOKI & TEMPO --> GRAF
  CF["Cloudflare tunnel (Proxmox host)"] --> GRAF
  USER["Browser"] -- "https://grafana.alienworkspace.dev" --> CF
```

| Piece | Where | Managed by |
|-------|-------|------------|
| **Grafana 13**, **Prometheus 3**, **Loki 3**, **Tempo 2.10**, node-exporter | **`observability-vm`** (192.168.1.91), `/opt/observability`, Docker Compose project **`observability`** | **`roles/observability`** via **`playbooks/04-observability.yml`** (play 1) |
| **Alloy collectors**, kube-state-metrics, node-exporter, Prometheus Operator **CRDs** (no operator) | Namespace **`monitoring`**, Helm releases **`k8s-monitoring`** (chart `grafana/k8s-monitoring`) and **`prometheus-operator-crds`** | **`roles/k8s_monitoring`** via **`playbooks/04-observability.yml`** (play 2) |
| Public URL **`grafana.alienworkspace.dev`** | Cloudflare tunnel on the Proxmox host → `http://192.168.1.91:3000` | **`group_vars/proxmox.yml`** `cloudflared_ingress` + **`playbooks/20-cloudflared.yml`** |

Cluster name label on every series/log/span: **`cluster="uhp-lab"`**.

---

## 2. Access

| What | Where |
|------|-------|
| Grafana (public) | **https://grafana.alienworkspace.dev** |
| Grafana (LAN) | `http://192.168.1.91:3000` |
| Prometheus UI (LAN only) | `http://192.168.1.91:9090` |

**Login:** user **`admin`**. The password is generated on the VM on first deploy and is **never stored in git**. Read it with:

```bash
ssh -i ~/.ssh/id_ed25519_enumahin -o IdentitiesOnly=yes devops@192.168.1.91 \
  'sudo cat /opt/observability/secrets/grafana-admin-password'
```

Create personal accounts in **Administration → Users** rather than sharing `admin`. Sign-up and anonymous access are disabled.

---

## 3. Using Grafana

### 3.1 Data sources (provisioned, read-only)

| Name | UID | Holds | Retention |
|------|-----|-------|-----------|
| **Prometheus** (default) | `prometheus` | Cluster + node + app metrics, Tempo span metrics, Patroni | **15 days / 12 GB** (whichever first) |
| **Loki** | `loki` | Pod logs (all namespaces), Kubernetes events, OTLP logs | **7 days** |
| **Tempo** | `tempo` | Distributed traces | **3 days** |

They are linked: a **trace id in a log line** becomes a *View trace* link; a **span** links to its logs (±5 min, same `service.name`) and to request-rate/latency metrics; Tempo's **service graph** is shown in *Explore → Tempo → Service Graph*.

### 3.2 Dashboards

| Folder | Dashboard | Use |
|--------|-----------|-----|
| Kubernetes | Views / Global, Namespaces, Nodes, Pods | Cluster capacity, pod CPU/memory, restarts |
| Infrastructure | Node Exporter Full | Hosts (cluster nodes + the observability VM) |
| Applications | Spring Boot 3.x Statistics, JVM (Micrometer) | Spring services that expose `/actuator/prometheus` |

### 3.3 Common queries

**Logs (Loki, LogQL)** — *Explore → Loki*, or *Drilldown → Logs*:

```logql
{namespace="uhp"}                                   # everything from the UHP namespace
{namespace="uhp", container="ehr"} |= "ERROR"       # errors from the bundled backend
{namespace="uhp"} | json | log_level="ERROR"        # once logs are ECS JSON (UHP_LOG_FORMAT=ecs)
{cluster="uhp-lab", job="integrations/kubernetes/eventhandler"}   # Kubernetes events
```

**Traces (Tempo, TraceQL)** — *Explore → Tempo* or *Drilldown → Traces*:

```traceql
{ resource.service.name = "uhp" && status = error }
{ span.http.response.status_code >= 500 }
{ duration > 2s }
```

**Metrics (Prometheus, PromQL)**:

```promql
sum by (namespace) (rate(container_cpu_usage_seconds_total{cluster="uhp-lab"}[5m]))
kube_pod_container_status_restarts_total{namespace="uhp"}
sum by (service) (rate(traces_spanmetrics_calls_total{status_code="STATUS_CODE_ERROR"}[5m]))
patroni_primary
```

---

## 4. Sending telemetry from a service (developers)

| Signal | What you do | Where it lands |
|--------|-------------|----------------|
| **Logs** | Nothing — write to **stdout**. Every pod in every namespace is collected. Prefer **JSON** (ECS/logstash) with `trace.id`/`span.id` so logs link to traces. | Loki |
| **Traces** | Export **OTLP** to the in-cluster receiver (below). | Tempo |
| **Metrics** | Either annotate the pod (§4.2), ship a **PodMonitor/ServiceMonitor** (§4.3), or push **OTLP metrics** to the receiver. | Prometheus |

### 4.1 OTLP endpoint

| Protocol | Endpoint |
|----------|----------|
| gRPC | `http://k8s-monitoring-alloy-receiver.monitoring.svc:4317` |
| HTTP | `http://k8s-monitoring-alloy-receiver.monitoring.svc:4318` (traces path **`/v1/traces`**) |

Standard SDK env vars work, e.g. `OTEL_EXPORTER_OTLP_ENDPOINT=http://k8s-monitoring-alloy-receiver.monitoring.svc:4318`, `OTEL_SERVICE_NAME=<service>`.

**Spring Boot (UHP services, Micrometer Tracing + OTel bridge):**

```yaml
MANAGEMENT_OTLP_TRACING_ENDPOINT: "http://k8s-monitoring-alloy-receiver.monitoring.svc:4318/v1/traces"
TRACING_SAMPLING_PROBABILITY: "1.0"
UHP_LOG_FORMAT: "ecs"        # JSON logs carrying trace/span ids
```

> ⚠ Never set `MANAGEMENT_OTLP_TRACING_ENDPOINT` to an **empty** value — Spring Boot creates the exporter whenever the key exists and refuses to start. Remove the key to disable export.
>
> ⚠ Logs and spans may carry **ids only** — never PHI, names or free text from patient records (UHP logging policy).

The UHP wiring is in the uhp repo: **`deployment/k8s/helm/ehr/values.yaml`** (`config:` + `podAnnotations`) and **`deployment/k8s/helm/uhp-cloud/values-lan.yaml`** (`monitoring.otlpTracesEndpoint`).

### 4.2 Scrape by annotation

Alloy scrapes any **ready** pod (or Service) annotated with:

```yaml
metadata:
  annotations:
    k8s.grafana.com/scrape: "true"
    k8s.grafana.com/metrics.portNumber: "9081"           # port serving metrics (need not be declared)
    k8s.grafana.com/metrics.path: "/actuator/prometheus" # default /metrics
    # optional: k8s.grafana.com/metrics.scrapeInterval: "30s", k8s.grafana.com/job: "my-job"
```

Spring services: serve the actuator on a **management port** (`MANAGEMENT_SERVER_PORT`); UHP's `MetricsScrapeSecurityConfiguration` only permits `/actuator/prometheus` there.

### 4.3 PodMonitor / ServiceMonitor

The **Prometheus Operator CRDs** (`monitoring.coreos.com/v1`) are installed, so charts can ship `PodMonitor` / `ServiceMonitor` objects (e.g. `uhp-cloud` with `monitoring.podMonitor.enabled: true`). **Alloy** scrapes them — there is **no Prometheus Operator**, so `PrometheusRule` objects are accepted but **not evaluated**, and there is no Alertmanager yet.

### 4.4 Do not deploy a second stack

The uhp repo's **`uhp-monitoring`** chart (in-cluster Prometheus/Grafana/Loki/Tempo) is superseded by this setup — do **not** sync it, or telemetry is collected twice.

---

## 5. Deployment and upgrades (operators)

```bash
cd ansible
INV="-i inventory.ini --private-key ~/.ssh/id_ed25519_enumahin"
ansible-playbook $INV playbooks/04-observability.yml                       # both plays
ansible-playbook $INV playbooks/04-observability.yml --limit observability-vm   # VM stack only
ansible-playbook $INV playbooks/04-observability.yml --limit k8s-master         # cluster collectors only
```

The VM play is idempotent: config changes restart only the affected container. The cluster play runs `helm upgrade --install --wait`.

**Prerequisites:** Terraform **`create_observability_vm = true`** (VM **110**, 6 GiB / 2 vCPU / 40G, cloud-init template `ubuntu-2404-32g`), the host in **`[observability]`** of `inventory.ini`, and **`02-k8s.yml`** done.

### 5.1 Versions (pinned)

| Component | Variable | Pinned |
|-----------|----------|--------|
| Grafana | `observability_grafana_image` | `grafana/grafana:13.3.2` |
| Prometheus | `observability_prometheus_image` | `prom/prometheus:v3.16.0` |
| Loki | `observability_loki_image` | `grafana/loki:3.7.11` |
| Tempo | `observability_tempo_image` | `grafana/tempo:2.10.10` — **stay on 2.x** until `tempo.yaml` is migrated to the 3.x format |
| node-exporter (VM) | `observability_node_exporter_image` | `prom/node-exporter:v1.13.1` |
| k8s-monitoring chart | `k8s_monitoring_chart_version` | `4.6.2` |
| Prometheus Operator CRDs chart | `k8s_monitoring_prometheus_operator_crds_version` | `33.0.2` |

Bump one at a time; re-run the play and check §5.4.

### 5.2 Ports on the VM

| Port | Service | Who connects |
|------|---------|--------------|
| 3000 | Grafana | Cloudflare tunnel, LAN browsers |
| 9090 | Prometheus (`/api/v1/write`, OTLP `/api/v1/otlp`) | Alloy (cluster) |
| 3100 | Loki (`/loki/api/v1/push`) | Alloy (cluster) |
| 4317 / 4318 | Tempo OTLP | Alloy receiver (cluster) |
| 9100 | node-exporter | Prometheus (local) |
| 127.0.0.1:3200 | Tempo query API | Grafana (compose network), health check |

Ingest ports have **no authentication** and are reachable from the whole LAN — keep the VM on the trusted network; only Grafana is published publicly (via the tunnel).

### 5.3 Customising

| Change | How |
|--------|-----|
| Retention | `observability_prometheus_retention_time/size`, `observability_loki_retention`, `observability_tempo_retention` (role defaults) |
| Extra scrape targets on the LAN | `observability_extra_scrape_configs` in **`group_vars/observability.yml`** (Patroni `:8008/metrics` is configured there) |
| Add a grafana.com dashboard | Append `{gnet_id, folder, name}` to `observability_grafana_dashboards`; `${DS_PROMETHEUS}`/`${DS_LOKI}` are rewritten to the provisioned uids |
| Your own dashboards | Create in the UI (they live in the Grafana DB volume) or commit JSON and provision it like the grafana.com ones |
| Cluster collection (namespaces, features) | **`roles/k8s_monitoring/templates/values.yaml.j2`** — see the chart's `values.yaml`/`AGENTS.md` for options |
| Public hostname | `cloudflared_ingress` in **`group_vars/proxmox.yml`** + `cloudflared tunnel route dns <tunnel-id> <hostname>` once, then `20-cloudflared.yml` |

### 5.4 Data and health

- Config: **`/opt/observability`** (compose file, `prometheus/`, `loki/`, `tempo/`, `grafana/provisioning`, `grafana/dashboards`).
- Data: Docker volumes **`observability_{prometheus,loki,tempo,grafana}-data`**.
- Secret: **`/opt/observability/secrets/grafana-admin-password`** (root + Grafana uid 472, mode 0400).

```bash
ssh devops@192.168.1.91 'cd /opt/observability && sudo docker compose ps && df -h /'
curl -s http://192.168.1.91:9090/-/ready; curl -s http://192.168.1.91:3100/ready
kubectl -n monitoring get pods          # 11 pods: alloy-*, kube-state-metrics, node-exporter, alloy-operator
```

End-to-end trace check: post a span to the receiver and fetch it from Tempo (`curl http://127.0.0.1:3200/api/v2/traces/<id>` on the VM).

---

## 6. Troubleshooting

| Symptom | Check |
|---------|-------|
| Grafana login loop at the public URL | `GF_SERVER_ROOT_URL` must be `https://grafana.alienworkspace.dev`; cookies are `Secure`, so use HTTPS. |
| No cluster metrics | `kubectl -n monitoring logs sts/k8s-monitoring-alloy-metrics -c alloy`; Prometheus must run with `--web.enable-remote-write-receiver`; VM reachable on **9090** from nodes. |
| No logs for a namespace | `kubectl -n monitoring logs ds/k8s-monitoring-alloy-logs -c alloy`; Loki `docker compose logs loki` for rate-limit / out-of-order errors. |
| App traces missing | App env has the OTLP endpoint (§4.1); `kubectl -n monitoring logs deploy/k8s-monitoring-alloy-receiver -c alloy`; Tempo on VM `docker compose logs tempo`. |
| Annotated pod not scraped | Pod must be **Ready**; annotation values are strings (`"true"`, `"9081"`); endpoint must answer without auth. |
| Log line has no *View trace* link | Logs need a 16–32 hex trace id as `trace=<id>`, `"trace.id":"<id>"`, `"traceId":"<id>"` or `trace_id=<id>` (Loki derived fields). |
| VM disk filling | Lower retention (§5.3); `docker system df`. |
| Tempo fails after an image bump | 3.x changed the config format — revert `observability_tempo_image` to 2.10.x. |

## 7. Known gaps

- **Frontend (Next.js)**: logs only — no browser/server tracing until OTel instrumentation is added to the app.
- **Platform services** (Keycloak, MinIO, Vault, CloudNativePG): metrics not scraped yet — enable their charts' ServiceMonitors/PodMonitors (CRDs exist).
- **Alerting**: no rule evaluation or Alertmanager; `PrometheusRule` objects are inert.
- **Old `loki-stack`** (namespace `logging`, `15-logging.yml`) still runs in parallel and can be retired.
- **SSO**: Grafana uses local accounts; Keycloak OIDC (`auth.alienworkspace.dev`) can be wired later.
