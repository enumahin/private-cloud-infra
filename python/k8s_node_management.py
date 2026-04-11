#!/usr/bin/env python3
from kubernetes import client, config

config.load_kube_config()  # Load kubeconfig from your Mac

v1 = client.CoreV1Api()
nodes = v1.list_node()
for node in nodes.items:
    print(f"Node: {node.metadata.name}, Status: {node.status.conditions[-1].type}")