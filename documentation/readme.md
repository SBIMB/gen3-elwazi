## 1. `README.md`

# MADIVA Gen3 Bare-Metal Cluster (`gen3-elwazi`)

* **Source of Truth:** `main` branch
* **Environment:** `gen3-dev.core.wits.ac.za` (`146.141.240.78`)
* **Base OS:** Ubuntu 22.04.5 LTS (Kernel `5.15.0-171-generic`, x86-64)
* **Cluster Runtime:** K3s `v1.31.4+k3s1` (`containerd://1.7.23-k3s2`), Helm `v3.13.1`

This repository documents and configures the MADIVA Gen3 Data Commons deployment at the Sydney Brenner Institute for Molecular Bioscience (SBIMB), hosting clinical, genomic, and metadata integration on the eLwazi Open Data Science Platform. Unlike standard public-cloud Gen3 deployments, this platform runs on a single-node bare-metal K3s cluster tailored for Wits institutional infrastructure.

### Architecture Summary

All external traffic enters through MetalLB (`146.141.240.78`) and is terminated by Traefik (`kube-system`), which routes requests using two Kubernetes APIs simultaneously:

* **Gen3 (`/`):** Routed via the **Gateway API** (`HTTPRoute/gen3-core-route`) to `revproxy-service:80`, which enforces Arborist/Fence auth checks and proxies directly to each microservice by URL path.
* **Grafana (`/grafana`):** Routed via the **Ingress API** (`grafana-standard-ingress`) to `monitoring-grafana` in the `monitoring` namespace.

Stateful workloads are split between `local-path` storage (PostgreSQL) and Longhorn block storage backed by `/mnt/gen3-storage` (MinIO 2Ti, Elasticsearch 30Gi, Prometheus 50Gi, Grafana 10Gi). See [02_Architecture.md](https://www.google.com/search?q=docs/02_Architecture.md) for the full system diagram and component breakdown.

### Repository & Infrastructure Map

Configuration, documentation, and ETL pipelines are split across three locations:

**1. Git Repository (`gen3-elwazi` — `main` branch)**

```text
gen3-elwazi/
├── README.md                          # Orientation, reading order, repo map, NIH acknowledgements
├── docs/
│   ├── 01_ADR.md                      # Architecture Decision Records (routing, storage, ES 7.10.2, secrets)
│   ├── 02_Architecture.md             # System diagram, edge/internal traffic flow, active & disabled components
│   ├── 03_Backup_DR.md                # Postgres pg_dump, Longhorn status, filtered Opaque secret backups, restore order
│   ├── 04_Master_Orchestration.md     # Bare-metal K3s, MetalLB, Traefik, Longhorn, and Gen3 Helm rebuild guide
│   ├── 05_Identity_Access.md          # Google OAuth (Fence) and RBAC policy mapping (Arborist / user.yaml)
│   ├── 06_Data_ETL.md                 # Cohort ETL workflow, metadata JSON submission, and file indexing
│   ├── 07_Data_Wiping.md              # Top-down Sheepdog UUID & Indexd GUID deletion protocol
│   ├── 08_Glossary.md                 # Institutional (MADIVA, AWIGEN, HDSS) and Gen3 microservice terminology
│   ├── 09_Startup_Checklist.md        # Day-one access, approvals, user.yaml sync, and gen3-client setup
│   ├── Routing.md                     # Detailed revproxy path table and dead stock-template routes
│   └── archive/                       # Retired docs (Secret_manager.md, Overview.md, Production_demo.md)
├── manifests/                         # Cluster routing & monitoring configs
│   ├── grafana-ingress.yaml           # Active Ingress API rule (/grafana)
│   ├── monitoring-values-grafana.yaml # kube-prometheus-stack Helm values
│   ├── revproxy-nginx-conf.yaml       # Exported live revproxy-nginx-conf ConfigMap
│   └── revproxy-nginx-subconf.yaml    # Exported live revproxy-nginx-subconf ConfigMap
├── schema/                            # Custom MADIVA data dictionary definitions (e.g., schema.json)
└── values.yaml                        # Sanitized Gen3 Helm values (no plaintext secrets)

```

**2. Host Server (`gen3-dev` — `146.141.240.78`)**

* `~/cluster_ops/` — **Untracked local directory.** Holds raw `Opaque` secret dumps (`gen3-raw-secrets-backup-*.yaml`), `values.yaml.secrets`, `user.yaml`, and TLS certificates. *Must be encrypted (`age`/`gpg`) and mirrored off-host for disaster recovery.*
* `/mnt/gen3-storage` (`/dev/sdb1`, 3.7T) — Physical disk backing Longhorn persistent volumes.
* `/etc/systemd/system/minio.service` — Legacy host-level MinIO daemon bound to `146.141.240.78:9000`/`9001`, running independently of the containerized `gen3-minio` pod.

**3. Wits HPC Cluster**

* Cohort joins, TSV cleanup, and JSON payload generation run on HPC worker nodes (SLURM) rather than the K3s node, submitting cleaned payloads to `[https://gen3-dev.core.wits.ac.za/api/](https://gen3-dev.core.wits.ac.za/api/)` via Python API scripts.

### Required Reading Order

Read the documentation in numeric order before modifying cluster configurations or ingesting data:

1. **[Architecture Decision Records](https://www.google.com/search?q=docs/01_ADR.md):** Explains *why* Mixed-API Traefik routing, Longhorn MinIO, Elasticsearch 7.10.2, JSON submissions, and raw `Opaque` secrets are used.
2. **[Architecture Overview](https://www.google.com/search?q=docs/02_Architecture.md):** Full system diagram, traffic flow, and active/disabled component inventory.
3. **[Backup & Disaster Recovery](https://www.google.com/search?q=docs/03_Backup_DR.md):** `pg_dump` requirements, Longhorn backup status, filtered secret exports, and cluster restore order.
4. **[Master Orchestration](https://www.google.com/search?q=docs/04_Master_Orchestration.md):** Step-by-step runbook for rebuilding the bare-metal K3s cluster from scratch.
5. **[Identity & Access](https://www.google.com/search?q=docs/05_Identity_Access.md):** Google OAuth (Fence) setup and Arborist RBAC policy management (`user.yaml`).
6. **[Data ETL & Ingestion](https://www.google.com/search?q=docs/06_Data_ETL.md):** Python ETL pipelines, JSON metadata uploads, and BAM/FASTQ file indexing.
7. **[Data Wiping & Reloading](https://www.google.com/search?q=docs/07_Data_Wiping.md):** Strict top-down Sheepdog UUID and Indexd GUID deletion protocol.
8. **[Domain & Architecture Glossary](https://www.google.com/search?q=docs/08_Glossary.md):** Definitions for MADIVA, AWIGEN, HDSS, sentinel codes, and Gen3 microservices.
9. **[Startup & Access Checklist](https://www.google.com/search?q=docs/09_Startup_Checklist.md):** Day-one approvals, `kubectl`/HPC access, `user.yaml` sync, and `gen3-client` setup.

* *Reference:* **[Routing Reference](https://www.google.com/search?q=docs/Routing.md)** for the full `revproxy` path table and dead stock-template routes.

### Acknowledgements



The *eLwazi* Open Data Science Platform is supported by the Office Of The Director, National Institutes Of Health (OD), National Institution of Biomedical Imaging and Bioengineering, and NIH award number 1 U2C EB 032224. This work is solely the responsibility of the authors and does not necessarily represent the official views of the National Institutes of Health.

---