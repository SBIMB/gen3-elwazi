# MADIVA Gen3 Routing & Ingress Architecture

All external traffic enters the single-node K3s cluster through MetalLB (`146.141.240.78`) and is terminated by Traefik (`kube-system`).

## 1. Edge Routing (MetalLB + Traefik)

Traefik handles TLS termination (`wits-tls-secret`) and splits edge traffic using two Kubernetes routing APIs simultaneously:

* **Grafana (`/grafana`):** Routed via the legacy **Ingress API** (`monitoring/grafana-standard-ingress`) to `monitoring-grafana:80`. Because `/grafana` is more specific than `/`, Traefik intercepts it before the Gen3 Gateway route, which is why Grafana works despite `revproxy` containing a dead `/grafana/` template rule pointing to a non-existent `grafana` namespace.
* **Gen3 (`/`):** Routed via the **Gateway API** (`default/traefik-gateway` → `HTTPRoute/gen3-core-route`) to `revproxy-service:80`.

> **Why Traefik forwards to `revproxy` instead of directly to microservices:** Following Kubernetes' retirement of `ingress-nginx` in March 2026, an attempt to map Traefik `HTTPRoutes` directly to backend microservices failed. Traefik cannot replicate `revproxy`'s internal Arborist authorisation checks (`auth_request /gen3-authz`), Fence authentication checks (`/authn-proxy`), or per-service credential swaps (such as replacing the caller's JWT with Basic Auth on `/mds-admin/`). All Gen3 traffic must pass through `revproxy` to preserve the RBAC security boundary.
>
> *(Note: `revproxy-service` also exposes NodePort `32158` as a Helm default, but live external traffic enters through MetalLB and Traefik on port 443 → `revproxy-service:80`.)*

## 2. Internal Routing (`revproxy`)

`revproxy` is Gen3's internal Nginx gateway. For each request, it validates authorisation via `/gen3-authz` (`arborist-service`) and authentication via `/authn-proxy` (`fence-service/user/anyaccess`), then proxies directly to the target microservice by URL path:

| URL Path | Target Service | Purpose |
| :--- | :--- | :--- |
| `/` (default) | `portal-service` | Gen3 Web UI (after CSRF and maintenance-mode checks) |
| `/api/` | `sheepdog-service` | Data submission (targeted by ETL upload scripts) |
| `/api/v0/submission/graphql`, `/api/v0/submission/getschema`, `/api/search` | `peregrine-service` | GraphQL queries and schema retrieval |
| `/index/`, `/index-admin/`, `/ga4gh/` | `indexd-service` | File GUID indexing and DRS metadata |
| `/user/`, `/user/register`, `/.well-known/` | `fence-service` | Google OAuth login and token issuance |
| `/user/data/download`, `/ga4gh/drs/v1/objects/*/access` | `presigned-url-fence-service` | Presigned MinIO/S3 download URLs |
| `/authz`, `/authz/mapping`, `/authz/policy`, `/authz/resources`, `/gen3-authz` | `arborist-service` | Policy evaluation and RBAC checks |
| `/mds/`, `/mds-admin/` | `metadata-service` | Flat metadata / Discovery records (Basic Auth swap on `/mds-admin/`) |
| `/guppy/` | `guppy-service` | Elasticsearch-backed exploration API |
| `/manifests/` | `manifestservice-service` | Cohort file manifest generation |
| `/wts/` | `workspace-token-service` | OIDC token exchange for workspaces |
| `/lw-workspace/` | `hatchery-service` | Jupyter workspace provisioning |
| `/lw-workspace/proxy/` | `ambassador-service` | Active Jupyter workspace proxying **only** |
| `/audit/` | `audit-service` | Audit logging *(enabled; runtime health unverified)* |
| `/ga4gh/wes/v2/` | `argo-wrapper-service:8000` | Workflow execution *(enabled; runtime health unverified)* |

## 3. Object Storage Data Path (`gen3-minio`)
API requests travial via this route: Traefik → `revproxy` → `presigned-url-fence-service`,  for presigned URLs, the actual file upload/download traffic bypasses Traefik and connects directly to the containerised MinIO `NodePort`:

* **S3 API (`gen3-minio`):** Exposed as `NodePort` `9000:31939/TCP` (`endpoint_url: http://146.141.240.78:31939` in `fence-config`). **Do not change this service to `ClusterIP`**, or presigned uploads/downloads from browsers will break.
* **MinIO Console (port `9001`):** Kept internal via `ClusterIP` (not exposed externally).

## 4. Stock Template / Dead Routes

`revproxy` inherits the upstream Gen3 Nginx template, which includes `location` blocks for services not deployed on this cluster. Ignore the following in `nginx -T` output:
* `/grafana/` and `/prometheus/` (point to non-existent `grafana` and `prometheus` namespaces; live Grafana is intercepted at Traefik).
* `/argo/`, `/argocd`, `/dicom-*`, `/orthanc/`, `/ohdsi-*`, `/shiny/`, `/explore/`, and the commented-out `ambassador-admin-service` route.

## 5. Configuration Backup

The live Nginx configuration is mounted from two Kubernetes ConfigMaps exported to the repository root:
* `revproxy-nginx-conf.yaml` (`revproxy-nginx-conf`)
* `revproxy-nginx-subconf.yaml` (`revproxy-nginx-subconf`)

Always scan exported ConfigMaps for hardcoded credentials before committing (runtime variables like `Authorization "$access_token"` are safe; MDS Basic Auth credentials live separately in the `metadata-g3auto` secret).