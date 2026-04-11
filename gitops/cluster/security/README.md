# Security (Falco, Kyverno, Trivy)

- **Falco** / **Tetragon**: runtime security; deploy via Helm in this namespace.
- **Kyverno**: policy engine; deploy via Helm, policies in gitops/cluster/security/policies.
- **Trivy**: image scanning in GitLab CI; optional in-cluster cron for image scans.

Add Helm-based Applications or manifests here.
