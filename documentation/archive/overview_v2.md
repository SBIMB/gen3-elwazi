MADIVA Gen3 Core Architecture & Routing (The Edge)
This document outlines the factual, empirical state of the single-node bare-metal architecture for the MADIVA Gen3 deployment, overriding all legacy configuration documentation.

1. Edge Routing & Ingress
The cluster's edge routing does not use the Traefik Gateway API or standard Nginx Ingress for the core platform. Traffic is managed natively by Gen3's Revproxy and Ambassador stack.

Primary Hostname: The environment is globally configured to respond to gen3-dev.core.wits.ac.za.

The Gatekeeper (revproxy): External traffic is captured by the revproxy-service.

Internal Routing (ambassador): revproxy forwards sanitized traffic to the Ambassador API Gateway (quay.io/datawire/ambassador), which actively resolves internal microservice endpoints (e.g., routing /mds to http://revproxy-service/mds).

2. Object Storage (MinIO)
Contrary to earlier legacy scripts, object storage is fully containerized and managed within the Kubernetes cluster rather than running natively on the Linux host OS.

Deployment: MinIO runs as an active Kubernetes pod (gen3-minio) managed within the default namespace.

Storage Backend (Longhorn): The gen3-minio Persistent Volume Claim (PVC) holds 2Ti of capacity and is successfully bound using the longhorn storage class.

Network Exposure: The MinIO S3 API (port 9000) is exposed via a NodePort (mapped to 31939), while the MinIO Console (port 9001) remains strictly internal via a ClusterIP.

3. Database & Search Persistence
Stateful data services in the cluster use differing storage classes based on their specific requirements:

PostgreSQL (gen3-db): The Helm-managed relational database (gen3-db-postgresql-0) utilizes an 8Gi volume bound to the lightweight local-path storage class.

Elasticsearch (gen3-elasticsearch): The search index engine utilizes a 30Gi volume bound to the distributed longhorn storage class.


## MADIVA Gen3 Database & State Management

This document outlines the stateful data services powering the Gen3 graph and search exploration layers.

### 1. PostgreSQL (The Graph Database)

The Gen3 platform's core PostgreSQL database is natively managed by the Bitnami Helm chart deployed within the `default` namespace, not via an external Docker container.

* **Deployment:** `gen3-db-postgresql-0` runs natively within the cluster.
* **Storage:** Utilizes an 8Gi volume bound to the lightweight `local-path` storage class.
* **Credential Management:** The `gen3-db` Helm release automatically generates the master database passwords and provisions the required Kubernetes secrets (`sheepdog-dbcreds`, `peregrine-dbcreds`, `indexd-dbcreds`, `metadata-dbcreds`, `arborist-dbcreds`) during deployment. No manual `kubeseal` encryption or `creds.json` generation is required for database access.

### 2. Elasticsearch (The Search Index)

Guppy relies on a standalone Elasticsearch release to serve data to the portal exploration page.

* **Deployment:** `gen3-elasticsearch-master-0` runs as an independent Helm release (`elastic/elasticsearch`).
* **Storage:** Utilizes a 30Gi persistent volume bound to the distributed `longhorn` storage class to prevent data loss on pod restarts.
* **Configuration:** Operates as a single-node cluster with the readiness probe strictly configured to `wait_for_status=yellow`.

---

## MADIVA Gen3 Identity & Access Configuration

This document defines the authentication provider and role-based access control (RBAC) mechanisms securing the portal.

### 1. Production Authentication (Google OAuth)

The cluster uses Google OAuth 2.0 as the sole Identity Provider (IdP), enabling Wits institutional accounts to authenticate.

* **Configuration:** The `fence` authentication module is configured in `values.yaml` with the `idp: google` block.
* **Credentials:** The Google Client ID and Client Secret are stored as Kubernetes secrets and injected directly into the Fence pods.

### 2. Access Control (`user.yaml`)

While Google authenticates the user, the Arborist microservice determines their permissions. These rules are governed by the `user.yaml` file.

* **Policies & Roles:** The configuration defines specific operational roles, including `mds_admin` (for Discovery page BibTeX ETL ingestion), `data_upload` (for manifest and file ingestion), and `workspace` (for JupyterLab access).
* **Resource Mapping:** Users are explicitly granted read/write access to specific dataset resources, such as `/programs/MADIVA/projects/Agincourt`.
* **User Allocation:** Institutional email addresses (e.g., specific `@wits.ac.za` accounts) are mapped directly to these policies within the YAML structure.

### 3. Applying Policy Updates

Updating the `user.yaml` file does not automatically propagate to the running cluster. To apply new roles or add new researchers, the `useryaml` job must be executed or the Arborist pods must be restarted to sync the updated policies into the database.