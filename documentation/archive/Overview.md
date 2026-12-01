This documentserves as the root `README.md` for the Gen3 node onboarding directory, establishing the exact hardware baselines and chronological execution order required to rebuild the Gen3 platform from a blank Ubuntu server.


Detailed information regarding microservice functionalities, software and overall workflow used can be found in the **documentation** folder in the SBIMB Gen3 repository
## Gen3 Startup 

### Cluster Stats & Prerequisites
This section outlines the current software and hardware for deploying a single-node instance of Gen3. These values have all been taken from the current instance as of November 2026, running on the `cloud08` machine.

* **OS:** Ubuntu 22.04 LTS bare-metal server.


* **Compute:** Minimum 16+ GiB RAM available. Elasticsearch alone requires a dedicated 1GiB request and 2GiB limit. The Linux kernel also requires substantial buffer space to manage disk I/O and prevent `kswapd0` CPU spikes.


* **Storage Block:** At least 3.6 TiB of raw physical storage mounted via LVM. For example, the `chipster` volume group formatted with the XFS file system.


* **Networking:** A static IP configured, with host firewall (`iptables`) ports 80, 443, 6443, 9000, and 9001 explicitly open to allow web, API, and MinIO traffic. IPv6 should be disabled via `sysctl` if internal routing conflicts occur.



### Step 1: Base Infrastructure & Orchestration

1. **K3s Bootstrap:** Install the Kubernetes runtime using the `v1.31.4+k3s1` installation script. **NB:** You must append `--disable servicelb --disable traefik` to prevent K3s from hijacking the ingress ports with legacy controllers.


2. **Helm Installation:** Download and execute the `get-helm-3` script to enable package management.


3. **Longhorn Storage Provisioner:** Apply the `longhorn.yaml` manifest to manage the 2 TiB Persistent Volume Claim allocated for Gen3 internal services.



### Step 2: External Dependencies (Host-Level)

Gen3 relies on several stateful data and messaging services that run more reliably outside the volatile K3s pod lifecycle.

1. **PostgreSQL Database:** Spin up the `gen3-dev-db` Docker container (Postgres 14) and initialize both the `gen3_db` database and the `gen3_schema`.


2. **Object Storage (MinIO):** Install the MinIO binary directly on the Linux host as a `systemd` service, mapping it to local XFS partitions (e.g., `/mnt/data/minio/drive{1..4}`).


3. **Reverse Proxy:** Configure the host-level NGINX server to securely proxy MinIO traffic on ports 9000/9001. This bypasses a known bug where the Gen3 `fence` microservice fails to parse URLs containing explicit port numbers.

4. **Architecture Note**: RabbitMQ & `ssjdispatcher` were excluded. The legacy event-driven pipeline utilising RabbitMQ for MinIO bucket notifications and `ssjdispatcher` for automated SQS file indexing has been intentionally bypassed. This keeps the single-node architecture lightweight and relies instead on batch-processing scripts during the data upload phase.  


### Step 3: The Cryptographic & Secrets Bootstrap
1. **TLS/SSL Certificates:**  Provided by Wits, stored in `gen3-elwazi/cert-staging`. These should be updated in accordance to the University's security policy regularly.


2. **Identity & Auth (`user.yaml`):** Configure the Google OAuth client credentials (or enable `MOCK_AUTH` for immediate isolated testing) and define the Arborist access policies.


3. **Secret Sealing:** Generate all raw passwords, base64 encode them, and encrypt them into `SealedSecret` Custom Resource Definitions using the `kubeseal` utility and the cluster's public certificate.



### Step 4: Core Gen3 Deployment & Routing (Updated)

**Helm gen3-dev Release**: Execute `helm upgrade gen3-dev gen3/gen3 -f values.yaml` to spin up the core microservices. This deployment natively provisions the active Revproxy and Ambassador pods to handle the API gateway and internal traffic routing.

**Edge Exposure**: Verify the revproxy-service is actively mapping external node traffic (e.g., port 80 to NodePort 32158) to feed into the Ambassador edge proxy.

**Elasticsearch & Guppy**: Deploy the standalone `gen3-elasticsearch` Helm chart and ensure the readiness probe is configured for a single-node setup `(wait_for_status=yellow)`.


### Step 5: Data Dictionary & Workspaces

1. **Dictionary Compilation:** Compile the custom MADIVA YAML nodes into `schema.json` and push them to the remote GitHub repository.


2. **Reset:** Redeploy the `sheepdog`, `peregrine`, and `portal` pods sequentially. This forces the microservices to drop their cache and load the new schema edges.


3. **Metadata Ingestion:** Run the Python ETL pipeline (`all_cleanup.py` and `build_mappings.py`) to map Postgres TSV exports into Gen3-ready JSON payloads, standardizing negative sentinels (e.g., `-999` to `999`). This step is specific to the MADIVA instance that is currently deployed. Similar ETL logic would be used for other datasets.


4. **Workspaces (Hatchery):** *(Note: This is our second documentation gap—setup instructions for JupyterLab workspaces are required).*