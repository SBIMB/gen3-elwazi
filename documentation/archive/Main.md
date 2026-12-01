# MADIVA Gen3 Bare-Metal Cluster (gen3-elwazi)

**Source of Truth:** `dev` branch
**Environment:** `gen3-dev.core.wits.ac.za` (Single-node K3s on Ubuntu 22.04)

Welcome to the MADIVA Gen3 platform repository. This system hosts the clinical, genomic, and metadata integration for the harmonised Madiva cohorts.

Unlike standard cloud Gen3 deployments, this is a custom, bare-metal single-node architecture designed specifically for Wits' Core Research Cluster infrastructure. We do not use Traefik, ArgoCD, RabbitMQ, or Sealed Secrets.

## 1. Repository & Infrastructure Map

The configuration and scripts for this platform are split between this repository, the host server, and the Wits HPC cluster.
 
* **`gen3-elwazi/` (This Repository):**
* `gen3/values.yaml`: The core configuration file for the Gen3 Helm chart. (Note: sensitive values are omitted here and managed locally).
* `test_data_dictionary/`: Custom MADIVA dictionary nodes (`schema.json`, `medical_history.yaml`, etc.) compiled into the graph database.
* `documentation/`: The centralised documentation and runbooks.


* **Host Server (`cloud08`):**
* `~/cluster_ops/`: **CRITICAL.** This is an untracked, offline directory residing directly on the host server. It contains the raw, base64-encoded Kubernetes secrets (e.g., `gen3-raw-secrets-backup-YYYY-MM-DD.yaml`).


* **Wits HPC Cluster:**
* The ETL pipelines and SLURM jobs do not run on the Gen3 K3s node. Scripts like `submit_etl.sh`, `all_cleanup.py`, `build_mappings.py`, and `bibtex_gen.py` reside on the HPC worker nodes where data manipulation occurs prior to API ingestion. Smaller scripts can be run locally, but it is recommended to create SLURM jobs and submit them via the cluster.



## 2. Required Reading Order

It is recommended to read the following documentation in this sequence to understand how the cluster operates before attempting to deploy or ingest data.

1. **[Architecture Decision Log (ADRs)](ADR.md):** Read this first. It explains exactly *why* certain standard Gen3 tools (Traefik, RabbitMQ, Kubeseal) are missing and how the custom API routing works.
2. **[Core Architecture & Routing](Routing.md):** Maps the traffic flow from the host NodePort (32158) through `revproxy` and into the Ambassador API gateway.
3. **[Backup & Disaster Recovery Protocol](Backup_DR.md):** Defines how Postgres state is managed internally, how Longhorn snapshots MinIO/Elasticsearch, and how to recover from the offline `~/cluster_ops/` secrets vault.
4. **[Identity & Access Configuration](Identity_Access.md):** Explains how Google OAuth authenticates users and how Arborist (`user.yaml`) authorises Wits researchers.
5. **[Master Orchestration Sequence](Orchestration.md):** The step-by-step runbook for rebuilding the entire cluster from a blank Ubuntu server up to a running portal.
6. **[Data ETL & Ingestion](Data_ETL.md):** Details the custom Python pipelines used to translate Postgres TSV exports into Gen3-compliant JSON payloads for Sheepdog and Indexd.
7. **[Data Wiping & Reloading](Data_Wiping.md):** The strict top-down API deletion protocol for fixing corrupted graph nodes without leaving orphaned records.

## 3. Deployment Flow

Changes to configuration or data dictionaries are not automatically synced via GitOps.

1. **Config Updates:** Modify `values.yaml` in this repository, test locally, and apply via `helm upgrade gen3-dev gen3/gen3 -f values.yaml` on the host.
2. **Schema Updates:** Modify the YAML nodes, compile `schema.json`, and commit. To apply to the live cluster, you must forcefully restart the `sheepdog`, `peregrine`, and `portal` pods to drop their local caches.
3. **Access Updates:** Modify `user.yaml` and execute the `useryaml` job to sync new researcher permissions into the Arborist database.