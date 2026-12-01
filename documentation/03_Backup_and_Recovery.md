# MADIVA Gen3 Backup and Disaster Recovery Protocol

This document defines the critical backup procedures for the single-node bare-metal cluster. Because the environment relies on localised storage (`local-path` and `longhorn`) and standard Kubernetes `Opaque` secrets, catastrophic node failure will result in total data loss if these specific components are not backed up to an external system.

## 1. Core Credentials (Raw Secrets Backup)

This cluster does not use a Sealed Secrets controller. All database passwords, API keys, and Google OAuth credentials exist as standard, base64-encoded Kubernetes secrets. To prevent permanent access loss in the event of node failure, these secrets must be manually backed up to your secure offline directory.

**Backup Command:**
Run this to dump all live credentials into a single backup file:

```bash
kubectl get secrets -n default -o yaml > ~/cluster_ops/gen3-raw-secrets-backup-$(date +%F).yaml

```

## 2. Relational State: PostgreSQL Database

The `gen3-db-postgresql-0` pod holds the core Sheepdog graph and Arborist policy data. Backups for this database and the patient data it contains are handled automatically by the internal cluster manager.

* **Backup:** Handled entirely by the internal cluster manager's scheduled jobs. No manual `pg_dump` execution is required on the host.
* **Restore:** Governed by the internal cluster manager's standard restoration protocols.

## 3. Object & Search Storage: Longhorn Volumes (MinIO & Elasticsearch)

MinIO (2TiB) and Elasticsearch (30GiB) run on Longhorn distributed block storage. The most reliable backup method is configuring Longhorn to snapshot and export the volumes to an external NFS share or an institutional S3 endpoint. Note, this backup has not been completed, and is a guide for potential future use.

**Configuration Steps:**

1. Port-forward the Longhorn UI to your local machine:
```bash
kubectl port-forward -n longhorn-system svc/longhorn-frontend 8000:80

```


2. Navigate to `http://localhost:8000` in your browser.
3. Go to **Settings > General > Backup Target** and configure your external NFS/S3 endpoint.
4. Go to **Volume**, select the `gen3-minio` and `gen3-elasticsearch-master-0` volumes, and create a recurring snapshot and backup schedule (e.g., nightly at 02:00).

## 4. Disaster Recovery (Total Node Loss)

If the bare-metal server suffers total hardware failure, execute this recovery sequence on the replacement hardware to rebuild the platform:

1. **Rebuild Base OS & Orchestration:** Install Ubuntu 22.04, K3s (using `--disable traefik`), Helm, and Longhorn.
2. **Restore Core Secrets First:** Copy your latest `gen3-raw-secrets-backup-YYYY-MM-DD.yaml` from your secure vault into `~/cluster_ops/` on the new server. Apply the secrets before doing anything else:
```bash
kubectl apply -f ~/cluster_ops/gen3-raw-secrets-backup-YYYY-MM-DD.yaml

```


3. **Deploy the Platform:** With secrets in place, clone the `gen3-elwazi` repository and deploy the Helm chart:
```bash
helm upgrade --install gen3-dev gen3/gen3 -f values.yaml

```


4. **Restore PostgreSQL:** Initiate the database restoration protocol via the internal cluster manager.
5. **Restore Large Volumes:** Port-forward the Longhorn UI, attach your Backup Target, and restore the MinIO and Elasticsearch volumes from the latest external snapshot.