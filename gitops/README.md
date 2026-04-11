# GitOps (ArgoCD)

This directory is the source of truth for cluster apps. ArgoCD watches this repo (or path) and syncs:

- **cluster/** — Platform: ArgoCD bootstrap, Istio, observability, security, chaos
- **apps/** — Demo applications

Usage:

- Install ArgoCD: `kubectl create namespace argocd && kubectl apply -k cluster/argocd/` (or Helm).
- Add Application pointing at this repo path `gitops/` (or `cluster/` for cluster-scoped apps).
