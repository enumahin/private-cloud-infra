Goal

3 LXCs: db1, db2, db3

db1 → primary/master

db2 & db3 → replicas/standbys

Workflow automated with:

    Terraform outputs → dynamic inventory

    Python → generates inventory & checks replication

    Ansible → installs PostgreSQL and configures replication

    Go CLI → optional commands to start/stop LXCs, check replication, simulate failover