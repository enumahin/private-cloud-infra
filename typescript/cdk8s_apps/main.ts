/**
 * CDK8s app definitions for GitOps / ArgoCD.
 * Install: npm i cdk8s cdk8s-cli
 * Generate: npx cdk8s synth && kubectl apply -f dist/
 * Or commit dist/*.yaml and point ArgoCD at this path.
 */
import { App, Chart, ChartProps } from "cdk8s";

class DemoAppChart extends Chart {
  constructor(scope: App, id: string, props?: ChartProps) {
    super(scope, id, props);
    // Add Deployment/Service via cdk8s-plus or raw k8s constructs.
    // Example: new k8s.KubeDeployment(this, "demo-api", { ... });
  }
}

const app = new App();
new DemoAppChart(app, "demo-app");
app.synth();
