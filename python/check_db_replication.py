#!/usr/bin/env python3
"""
Check PostgreSQL replication status on replicas.
Uses PRIMARY and REPLICAS from env (comma-separated) or defaults to multi-AZ IPs.
"""
import os
import psycopg2

# Multi-AZ defaults (db1=az1, db2=az2, db3=az3); override via env
PRIMARY = os.environ.get("PRIMARY", "192.168.10.40")
REPLICAS = os.environ.get("REPLICAS", "192.168.11.41,192.168.12.42").split(",")

def check_replica(replica_ip):
    conn = psycopg2.connect(host=replica_ip, user="replicator", password="replica_pass", dbname="postgres")
    cur = conn.cursor()
    cur.execute("SELECT pg_last_wal_receive_lsn(), pg_last_wal_replay_lsn();")
    receive, replay = cur.fetchone()
    print(f"Replica {replica_ip}: receive={receive}, replay={replay}")
    cur.close()
    conn.close()

for replica in REPLICAS:
    check_replica(replica)