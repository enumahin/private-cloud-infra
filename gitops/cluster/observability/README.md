# Cluster observability

Not managed through GitOps. Observability runs on the **observability VM** (Grafana, Prometheus, Loki, Tempo) with **Grafana Alloy** collectors in namespace **`monitoring`**, both deployed by **`ansible/playbooks/04-observability.yml`** — see **[../../../OBSERVABILITY.md](../../../OBSERVABILITY.md)**. The older loki-stack from **`ansible/playbooks/15-logging.yml`** is superseded.

Parent: [../../README.md](../../README.md)
