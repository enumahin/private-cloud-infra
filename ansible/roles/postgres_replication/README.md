# postgres_replication (legacy)

This role configured manual primary/replica PostgreSQL with `pg_basebackup`. The active database playbook (`playbooks/05-databases.yml`) now uses **`patroni_ha`** (etcd + Patroni + HAProxy) for automatic failover.

You can still include this role from a custom playbook if you need the old behaviour on a throwaway lab host.
