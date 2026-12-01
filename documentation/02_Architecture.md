# Architecture Overview (The Edge to the Database)

This cluster utilises a bare-metal single-node K3s architecture with Mixed-API path-based routing to share the edge load balancer between the Gen3 platform and the monitoring stack.

### System Diagram

```mermaid
flowchart TD
    User([Browser / ETL Client]) -->|HTTPS :443| MetalLB[MetalLB<br/>146.141.240.78]
    MetalLB --> Traefik[Traefik<br/>kube-system · TLS Termination]

    %% Edge Split
    Traefik -->|/grafana<br/>Ingress API: grafana-standard-ingress| Grafana[Grafana<br/>monitoring ns · 10Gi Longhorn]
    Grafana --> Prom[Prometheus<br/>50Gi Longhorn]

    Traefik -->|/<br/>Gateway API: HTTPRoute gen3-core-route| Revproxy[revproxy-service :80<br/>Nginx Gateway]

    %% Auth Checks
    Revproxy -.->|/gen3-authz| Arborist[arborist-service]
    Revproxy -.->|/authn-proxy| Fence[fence-service]

    %% Core Gen3 Services
    Revproxy -->|/| Portal[portal-service]
    Revproxy -->|/api/| Sheepdog[sheepdog-service]
    Revproxy -->|/api/v0/submission/graphql<br/>/api/search| Peregrine[peregrine-service]
    Revproxy -->|/index/, /ga4gh/| Indexd[indexd-service]
    Revproxy -->|/user/| Fence
    Revproxy -->|/user/data/download<br/>/ga4gh/drs/.../access| Presigned[presigned-url-fence]
    Revproxy -->|/mds/| MDS[metadata-service]
    Revproxy -->|/guppy/| Guppy[guppy-service]
    Revproxy -->|/manifests/| Manifest[manifestservice]
    Revproxy -->|/wts/| WTS[workspace-token-service]
    Revproxy -->|/lw-workspace/| Hatchery[hatchery-service]
    Revproxy -->|/lw-workspace/proxy/| Ambassador[ambassador-service<br/>Workspaces Only]

    %% Data & Storage Layer
    Sheepdog & Peregrine & Arborist & Fence & Indexd & MDS --> PG[(PostgreSQL<br/>gen3-db-postgresql-0<br/>8Gi local-path)]
    PG -->|Tube ETL| ES[(Elasticsearch 7.10.2<br/>30Gi Longhorn)]
    Guppy --> ES
    Presigned --> MinIO[(MinIO · gen3-minio<br/>2Ti Longhorn)]

    %% Host Warning
    HostMinIO[Legacy Host minio.service<br/>146.141.240.78:9000/9001<br/>Separate from K3s]
    style HostMinIO fill:#3b2626,stroke:#d9534f,stroke-dasharray: 5 5,color:#fff

```

### The Traffic Flow

```text
Browser / ETL Client → MetalLB (146.141.240.78) → Traefik (TLS Termination)
├─ /grafana  (Ingress API: grafana-standard-ingress) → monitoring-grafana (monitoring ns)
└─ /         (Gateway API: HTTPRoute gen3-core-route) → revproxy-service:80
      revproxy (Arborist /gen3-authz + Fence /authn-proxy check)
      ├─ /api/                           → sheepdog-service
      ├─ /api/v0/submission/graphql      → peregrine-service
      ├─ /api/v0/submission/getschema    → peregrine-service
      ├─ /api/search                     → peregrine-service
      ├─ /index/, /index-admin/, /ga4gh/ → indexd-service
      ├─ /user/, /.well-known/           → fence-service
      ├─ /user/data/download             → presigned-url-fence-service
      ├─ /ga4gh/drs/v1/objects/*/access  → presigned-url-fence-service
      ├─ /mds/, /mds-admin/              → metadata-service
      ├─ /guppy/                         → guppy-service
      ├─ /manifests/                     → manifestservice-service
      ├─ /wts/                           → workspace-token-service
      ├─ /lw-workspace/                  → hatchery-service
      ├─ /lw-workspace/proxy/            → ambassador-service (workspaces only)
      └─ / (default)                     → portal-service

```

*(Note: `revproxy-service` also exposes NodePort `32158` as a Helm default, but live external traffic enters through MetalLB and Traefik on port 443 → `revproxy-service:80`. Because Traefik matches `/grafana` before `/`, Grafana traffic is intercepted before reaching `revproxy`'s dead stock-template `/grafana/` rule.)*

### Active Core Components

* **MetalLB:** Bare-metal load balancer (`metallb-system`, pool `k3s-gen3-dev-pool`) dynamically assigning `146.141.240.78` to the cluster.

* **Traefik:** Deployed via Helm (`kube-system`). Terminates TLS on `146.141.240.78` and routes traffic using **both** the Kubernetes Gateway API (for Gen3) and the legacy Ingress API (for Grafana).
* **revproxy:** Gen3's internal Nginx gateway. Intercepts requests, enforces Arborist authorization (`/gen3-authz`) and Fence authentication (`/authn-proxy`), and proxies traffic by URL path directly to each microservice.
* **ambassador:** Proxies active Jupyter workspace traffic (`/lw-workspace/proxy/`) only; it is not in the main Gen3 API path.
* **PostgreSQL (`gen3-db-postgresql-0`):** Relational database (Bitnami Helm chart, 8Gi `local-path` PVC) storing Sheepdog's graph, Arborist's policies, Fence's users, and Indexd's file pointers.

* **MinIO (`gen3-minio`):** Containerised object storage (`RELEASE.2024-12-18T13-15-44Z`) backed by a 2Ti Longhorn volume, replacing AWS S3.
    * **Architecture Warning:** A legacy, native `minio.service` is also running directly on the Ubuntu host OS bound to `146.141.240.78:9000`/`9001`. It is completely separate from the containerised Longhorn instance; administrators must verify endpoints in ETL scripts and avoid conflating the two datastores.  
  * Exposed via NodePort 9000:31939/TCP so that external browsers and node clients can perform data transfers directly without converting to clusterIP 

* **Longhorn (`longhorn-system`):** Block storage provisioner for `mnt/gen3-storage` (`/dev/sdb1`, 3.7T). PVCs for Minio are 2Ti, for Prometheus 50Gi, Elasticsearch 30 Gi and Grafana with 10 Gi  partitions.

* **Grafana/Prometheus:**

* **Elasticsearch (`gen3-elasticsearch-master-0`):** Standalone search engine (`quay.io/cdis/elasticsearch:7.10.2`, 30Gi Longhorn PVC) populated from PostgreSQL by Tube ETL to power Guppy.

* **Tube (`etl-cronjob`):** ETL worker that reads the Postgres graph and flattens it into Elasticsearch indices for Guppy.

* **sheepdog & peregrine:** Graph database submission (`/api/`) and GraphQL query (`/api/v0/submission/graphql`, `/api/search`) microservices.

* **fence & presigned-url-fence:** Identity/Google OAuth (`/user/`) and presigned S3/MinIO download URL issuance.

* **arborist:** Role-based access control (RBAC) policy engine queried by `revproxy` at `/gen3-authz`.

* **indexd:** File indexing service mapping MinIO object GUIDs to metadata hashes and DRS endpoints.

* **portal, guppy, metadata-service (MDS), manifestservice, hatchery, & wts:** Frontend UI, exploration API, flat discovery metadata, cohort manifests, and Jupyter workspace provisioning/token services.
* **audit & argo-wrapper:** Enabled in `values.yaml` (`/audit/` and `/ga4gh/wes/v2/`), though runtime health is currently unverified.

### Disabled Components

* **ingress-nginx:** Retired upstream in March 2026; replaced by Traefik to avoid unpatched ingress controllers and redundant edge routing layers.

* **ssjdispatcher & RabbitMQ:** Disabled. File indexing and data ingestion are handled synchronously via custom Python ETL scripts.

* **Sealed Secrets (`kubeseal`):** Disabled. Standard `Opaque` Kubernetes secrets are used. Local copies currently reside in `~/cluster_ops/` on the host, which must be encrypted (`age` or `gpg`) and mirrored off-host for disaster recovery.

* **cert-manager:** Inactive. Certificates need to be corroborated through Wits ICT and managed manually in the deployment.