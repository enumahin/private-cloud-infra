# GitOps (Argo CD)

This directory is the **Git source** Argo CD syncs after the cluster is bootstrapped.

## Layout

| Path | Purpose |
|------|---------|
| **`cluster/`** | Platform: Argo CD bootstrap, Istio, observability, security, chaos |
| **`apps/`** | Demo applications (API, frontend) |

## Install (this repo)

1. **`ansible/playbooks/07-ingress.yml`** — ingress-nginx (required for Argo CD UI via Ingress).
2. **`ansible/playbooks/13-app-deployments.yml`** — Helm **`argo/argo-cd`**; Ingress enabled by default (`argocd.alienworkspace.dev`).
3. Edit **`cluster/argocd/application-root.yaml`**: set **`spec.source.repoURL`** to your Git remote.
4. Apply the root Application (or let a follow-up sync create child apps).
5. **`ansible/playbooks/20-cloudflared.yml`** — Cloudflare Tunnel (after **`03-ci-cd.yml`**, **`07-ingress.yml`**, **`13-app-deployments.yml`**).

**UI:** `https://argocd.alienworkspace.dev` (Cloudflare Tunnel). LAN fallback: ingress NodePort `:30638` with `Host: argocd.alienworkspace.dev`.  
**Password:** `kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d`

Manual bootstrap (without Ansible) is possible via `kubectl apply -k cluster/argocd/` — prefer **`13-app-deployments.yml`** for consistency with this lab.
