# Istio (service mesh)

Deploy via Helm in CI or ArgoCD:

- Add Helm repo: `helm repo add istio https://istio-release.storage.googleapis.com/charts`
- Install: `helm install istio-base istio/base -n istio-system --create-namespace`
- Install istiod: `helm install istiod istio/istiod -n istio-system`
- Optional: `helm install istio-ingressgateway istio/gateway -n istio-system`

For ArgoCD, use an Application with helm source pointing at the Istio chart, or place rendered manifests here.
