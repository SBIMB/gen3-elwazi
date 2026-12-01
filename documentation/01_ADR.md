# MADIVA Gen3 Architecture Decision Log (ADRs)

This document captures the historical context and technical reasoning behind the specific architectural choices made for the current `gen3-dev` deployment.

These deviations from the standard upstream Gen3 deployment were intentional and necessary for stability on this specific institutional infrastructure, given the time-constraints.

## ADR 1: Mixed-API Edge Routing via MetalLB, Traefik, and `revproxy`
* **Status:** Accepted
* **Date:** 2026-03 (Verified 2026-11)
* **Context:** Bare-metal K3s lacks cloud load balancers, and Kubernetes retired `ingress-nginx` in March 2026. An earlier attempt to route Traefik `HTTPRoutes` directly to Gen3 microservices failed because Traefik cannot replicate `revproxy`'s internal authorisation checks.
* **Decision:** MetalLB (`146.141.240.78`) and Traefik (`kube-system`) terminate TLS and handle all external traffic using two Kubernetes routing APIs simultaneously:
  * **Gen3 (`/`):** Gateway API (`default/traefik-gateway` → `HTTPRoute/gen3-core-route`) forwards all traffic to `revproxy-service:80`. `revproxy` enforces Arborist (`/gen3-authz`) and Fence (`/authn-proxy`) checks and proxies directly to each microservice by URL path. (`ambassador-service` handles `/lw-workspace/proxy/` Jupyter workspace traffic only.)
  * **Grafana (`/grafana`):** Ingress API (`monitoring/grafana-standard-ingress`) intercepts `/grafana` before `/` and routes to `monitoring-grafana:80`.
* **Consequences:** Insulates the cluster from `ingress-nginx` retirement while preserving Gen3's RBAC boundary. Leaves two routing APIs (Gateway + Ingress) and duplicate `traefik-gateway` objects (`default` and `kube-system`) to maintain (see `Routing.md` and `Issues.md`). Alternative routing methods are being considered by the Gen3 team.

## ADR 2: Data Ingestion via Python API Scripts Instead of RabbitMQ or UI
* **Status:** Accepted
* **Date:** 2026-07
* **Context:** Upstream Gen3 uses RabbitMQ + `ssjdispatcher` for asynchronous file indexing and a web UI for TSV uploads.
* **Decision:** Exclude RabbitMQ and `ssjdispatcher`. Run clinical joins, enum cleaning, Indexd patching, and Sheepdog `PUT` submissions via Python ETL scripts (`build_mappings.py`, `all_cleanup.py`, `data_upload.py`, `submit_metadata.py`) executed on Wits HPC SLURM nodes.
* **Consequences:** Avoids UI timeouts on 67,463 subjects and 1.4 TB of microbiome files. It also eliminates broker overhead on a single node, at the cost of manual Indexd blank-record patching (see `Data_file_uploads.md`).

## ADR 3: Containerised MinIO (2 TiB) on Longhorn
* **Status:** Accepted (Cleanup Pending)
* **Date:** 2026-05
* **Context:** Legacy docs instructed running MinIO natively on the host OS behind an NGINX proxy.
* **Decision:** Run MinIO as a Kubernetes pod (`gen3-minio`) backed by a **2 TiB** Longhorn PVC on `/mnt/gen3-storage` (`/dev/sdb1`, 3.7 TB).
* **Consequences:** Keeps object storage inside Kubernetes and within physical disk limits. **Operational Warnings:** (1) Longhorn external backups to S3/NFS are **not configured** (see `03_Backup_DR.md`); (2) Elasticsearch does not require Longhorn backups because Tube rebuilds it from PostgreSQL; (3) a legacy host-level `minio.service` (`146.141.240.78:9000`/`9001`) is still running on Ubuntu and must be verified unused and decommissioned so endpoints are not conflated.

## ADR 4: Standard `Opaque` Kubernetes Secrets over Kubeseal
* **Status:** Accepted (Off-Host Encryption Pending)
* **Date:** 2026-05
* **Context:** Earlier drafts recommended `kubeseal` (Sealed Secrets) for GitOps.
* **Decision:** Do not install `sealed-secrets-controller`. Maintain credentials as standard `Opaque` and `kubernetes.io/tls` Kubernetes secrets.
* **Consequences:** Avoids losing repository decryption if the single node's master key is destroyed, **but** `~/cluster_ops/` lives on the same host and provides zero protection against hardware loss. Filtered secret exports (excluding `sh.helm.release.*`) must be encrypted with `age` or `gpg` and mirrored off-host (see `03_Backup_DR.md`). This should be changed in production.

## ADR 5: Bitnami PostgreSQL Helm Chart over Standalone Docker
* **Status:** Accepted (Backup Action Required)
* **Date:** 2026-03
* **Context:** Legacy docs deployed PostgreSQL 14 in a standalone host Docker container.
* **Decision:** Run PostgreSQL inside K3s via the Bitnami Helm chart (`gen3-db-postgresql-0`) on an 8 GiB `local-path` PVC.
* **Consequences:** Simplifies credential wiring (`*-dbcreds`), **but** the Bitnami chart on `local-path` does not back itself up. Because this database holds all graph metadata and patient records, configuring an automated daily `pg_dump` to off-host storage is an operational priority (see `03_Backup_DR.md`). Note that regular backups are performed for the cluster through the administrator as well.

## ADR 6: Standalone Elasticsearch (`7.10.2`) as a Separate Helm Release
* **Status:** Accepted (Image Verification Pending)
* **Date:** 2026-06
* **Context:** Gen3's bundled dev Elasticsearch (`global.dev: true`) disables persistence and overwrites custom config. Guppy requires Elasticsearch 7.x mappings that break on ES 8.x.
* **Decision:** Deploy `gen3-elasticsearch` as an independent Helm release pinned to `7.10.2`, backed by a 30 GiB Longhorn PVC with `wait_for_status=yellow` readiness checks for single-node operation.
* **Consequences:** Preserves indices across restarts without touching main `values.yaml`. (Note: Reconcile `Elasticsearch_setup.md`, which prescribes `docker.elastic.co/elasticsearch/elasticsearch:7.10.2`, against the live pod currently running `quay.io/cdis/elasticsearch:7.10.2`.) (Change this in the setup, where the image tag was appended in this file instead).

## ADR 7: JSON Payloads over Web UI TSV Uploads for File Nodes
* **Status:** Accepted
* **Date:** 2026-11
* **Context:** Submitting large file-node datasets via the Data Portal's TSV uploader triggered timeouts, empty `type` column parser errors, and dot-notation parent link failures.
* **Decision:** Generate structured JSON arrays (`submission_files_node.json`) and submit directly via idempotent Sheepdog API `PUT` requests.
* **Consequences:** Reliable bulk submission with chunked error isolation; requires token-refresh handling in the Python submission script for long runs.

## ADR 8: Retirement of Host-Level NGINX MinIO Proxy
* **Status:** Accepted
* **Date:** 2026-05
* **Context:** Legacy `Overview.md` and `Routing.md` prescribed a host-level NGINX reverse proxy on `cloud05.core.wits.ac.za` to hide MinIO's `:9000` port from Fence.
* **Decision:** Do not run nginx.service on the host OS; expose the containerised gen3-minio S3 API directly via Kubernetes NodePort 31939 ([http://146.141.240.78:31939](http://146.141.240.78:31939)), which fence-config uses as its endpoint_url for presigned uploads and downloads.
* **Consequences:** Removes an extra host-level proxy layer to maintain; `nginx.service` is confirmed absent on `gen3-dev`.
   
