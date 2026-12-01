# Master Orchestration Sequence (Bare-Metal Rebuild Runbook)

This runbook defines the chronological sequence for building the `gen3-dev` (`gen3-dev.core.wits.ac.za`, `146.141.240.78`) single-node K3s cluster from a clean Ubuntu 22.04 server.

> **Disaster Recovery Note:** If rebuilding after total hardware loss with existing backups, follow the restore order in `03_Backup_DR.md` (specifically, restore the Longhorn `gen3-minio` PVC *before* installing the `gen3-minio` Helm chart).

---

## 1. Host Prerequisites & Hardware Baseline

* **OS:** Ubuntu 22.04 LTS (x86-64) with static IP `146.141.240.78`.
* **Compute:** Minimum 16+ GiB RAM (Elasticsearch requires 1 GiB request / 2 GiB limit, and the Linux kernel needs buffer headroom to avoid `kswapd0` spikes; see `Linux_cache_troubleshooting_guide.md`).
* **Storage:** Dedicated raw storage disk mounted at `/mnt/gen3-storage` (`/dev/sdb1`, ~3.7 TB) for Longhorn persistent volumes.
* **Firewall (`iptables` / Wits Network):** Ports `80`, `443`, `6443` (K8s API), and `31939` (MinIO `NodePort` for presigned S3 transfers) must be reachable on the Wits network/VPN.

### Host Kernel Tuning (Required for Elasticsearch & Longhorn)
```bash
# Required by Elasticsearch (7.10.2)
echo "vm.max_map_count=262144" | sudo tee -a /etc/sysctl.conf
sudo sysctl -p

# Required by Longhorn on Ubuntu 22.04
sudo apt-get update && sudo apt-get install -y open-iscsi nfs-common
sudo systemctl enable --now iscsid
```

---

## 2. Phase 1: Base Cluster (K3s & Helm)

Disable K3s's bundled `servicelb` and `traefik` so MetalLB and Helm-managed Traefik v3 can be installed cleanly without controller conflicts:

```bash
# 1. Install pinned K3s version
curl -sfL [https://get.k3s.io](https://get.k3s.io) | INSTALL_K3S_VERSION="v1.31.4+k3s1" sh -s - \
  --disable servicelb \
  --disable traefik

# 2. Set up a private kubeconfig (avoid world-readable /etc/rancher/k3s/k3s.yaml)
mkdir -p ~/.kube
sudo cp /etc/rancher/k3s/k3s.yaml ~/.kube/config
sudo chown "$USER:$USER" ~/.kube/config
chmod 600 ~/.kube/config
export KUBECONFIG=~/.kube/config

# 3. Install Helm 3
curl -fsSL [https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3](https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3) | bash
```

---

## 3. Phase 2: Edge Networking & Storage (MetalLB, Traefik, Longhorn)

### A. MetalLB (`146.141.240.78`)
```bash
helm repo add metallb [https://metallb.github.io/metallb](https://metallb.github.io/metallb)
helm repo update

helm upgrade --install metallb metallb/metallb \
  --namespace metallb-system --create-namespace
```
Wait for `metallb-controller` and `metallb-speaker` to be `Running`, then apply the `IPAddressPool` (`k3s-gen3-dev-pool` for `146.141.240.78/32`) and `L2Advertisement` manifests.

### B. Traefik (Gateway API + Ingress API)
Install the Kubernetes Gateway API Standard CRDs, then deploy Traefik into `kube-system` with both providers enabled:

```bash
# 1. Install Gateway API CRDs
kubectl apply -f [https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.2.1/standard-install.yaml](https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.2.1/standard-install.yaml)

# 2. Install Traefik via Helm
helm repo add traefik [https://traefik.github.io/charts](https://traefik.github.io/charts)
helm repo update

helm upgrade --install traefik traefik/traefik \
  --namespace kube-system \
  --set providers.kubernetesGateway.enabled=true \
  --set providers.kubernetesIngress.enabled=true
```
Verify Traefik receives the MetalLB external IP (`146.141.240.78`) via `kubectl get svc -n kube-system traefik`.

### C. Longhorn Block Storage
```bash
helm repo add longhorn [https://charts.longhorn.io](https://charts.longhorn.io)
helm repo update

helm upgrade --install longhorn longhorn/longhorn \
  --namespace longhorn-system --create-namespace \
  --set defaultSettings.defaultDataPath="/mnt/gen3-storage" \
  --set persistence.defaultClassReplicaCount=1
```

---

## 4. Phase 3: Secrets & TLS Bootstrap

This cluster uses standard `Opaque` and `kubernetes.io/tls` secrets (no `kubeseal`).

1. Pull and decrypt the latest off-host vault archive into `~/cluster_ops/` (see `03_Backup_DR.md`).
2. Apply the filtered `Opaque` secrets (Google OAuth, `fence-jwt-keys`, `metadata-g3auto`, `*-dbcreds`, MinIO credentials) and TLS secret (`wits-tls-secret`) to the `default` namespace:
   ```bash
   kubectl apply -f ~/cluster_ops/gen3-opaque-secrets-YYYY-MM-DD.yaml
   kubectl apply -f ~/cluster_ops/gen3-tls-secrets-YYYY-MM-DD.yaml
   ```
3. Ensure `~/cluster_ops/values.yaml.secrets` and `~/cluster_ops/user.yaml` are present locally (`chmod 600`).

---

## 5. Phase 4: Stateful Data Services

Clone the repository (`main` branch):
```bash
git clone [https://github.com/SBIMB/gen3-elwazi.git](https://github.com/SBIMB/gen3-elwazi.git) ~/gen3-elwazi
cd ~/gen3-elwazi
```

### A. PostgreSQL (`gen3-db`)
Deployed as a Bitnami Helm release on an 8 GiB `local-path` PVC:
```bash
helm repo add bitnami [https://charts.bitnami.com/bitnami](https://charts.bitnami.com/bitnami)
helm upgrade --install gen3-db bitnami/postgresql \
  --namespace default \
  --set primary.persistence.storageClass=local-path \
  --set primary.persistence.size=8Gi
```

### B. MinIO (`gen3-minio`)
Deployed on a **2 TiB** Longhorn PVC. The S3 API (`9000`) **must** be exposed via `NodePort 31939` so external browsers and Wits HPC clients can execute presigned uploads/downloads directly against `http://146.141.240.78:31939` (matching `endpoint_url` in `fence-config`), while the console (`9001`) remains `ClusterIP`:
```bash
helm repo add minio [https://charts.min.io/](https://charts.min.io/)
helm upgrade --install gen3-minio minio/minio \
  --namespace default \
  --set mode=standalone \
  --set persistence.storageClass=longhorn \
  --set persistence.size=2Ti \
  --set service.type=NodePort \
  --set service.nodePort=31939
```
> **Note:** Do not install or run a host-level `minio.service` on Ubuntu; it conflicts on port `9000` and is completely isolated from Longhorn.

### C. Elasticsearch (`gen3-elasticsearch`)
Deployed as a standalone Helm release pinned to `7.10.2` on a **30 GiB** Longhorn PVC with single-node `wait_for_status=yellow` readiness checks. Follow the full `elasticsearch-values.yaml` procedure in `Elasticsearch_setup.md`.

---

## 6. Phase 5: Core Gen3 Platform & Edge Routes

### A. Deploy Gen3 (`gen3-dev`)
```bash
helm repo add gen3 [https://helm.gen3.org](https://helm.gen3.org)
helm repo update

helm upgrade --install gen3-dev gen3/gen3 \
  --namespace default \
  -f gen3/values.yaml \
  -f ~/cluster_ops/values.yaml.secrets
```

### B. Apply Edge Routing
```bash
# Gen3 Gateway API route ("/" → revproxy-service:80)
kubectl apply -f traefik/050-gateway-api.yaml
kubectl apply -f traefik/051-httproute.yaml
```
*(Verify `HTTPRoute/gen3-core-route` shows `Accepted: True` and `ResolvedRefs: True`.)*

---

## 7. Phase 6: Post-Deploy Bootstraps

### A. Initialise Indexd Service Accounts
Create the internal service accounts (`fence`, `sheepdog`, `gateway`) inside Indexd from `indexd-service-creds` (`ssj` is omitted because `ssjdispatcher`/RabbitMQ are disabled):
```bash
for u in fence sheepdog gateway; do
  PASS=$(kubectl get secret indexd-service-creds -n default -o jsonpath="{.data.$u}" | base64 -d)
  kubectl exec deploy/indexd-deployment -n default -- \
    python /indexd/bin/index_admin.py create --username "$u" --password "$PASS"
done
```

### B. Create Required MinIO Buckets
Create the data bucket and the `madiva-manifests` bucket (required for the portal's "Export to Workspace" button; missing it causes `403 Forbidden` on `/manifests/`):
```bash
kubectl exec -it deployment/gen3-minio -n default -- sh
# Inside pod:
mc alias set myminio http://localhost:9000 <decoded-rootUser> <decoded-rootPassword>
mc mb myminio/madiva-manifests
exit
```

### C. Sync Arborist RBAC Policies (`user.yaml`)
```bash
kubectl delete job useryaml -n default --ignore-not-found
kubectl apply -f useryaml-job.yaml
kubectl logs job/useryaml -n default
```

### D. Deploy Monitoring Stack (`monitoring` Namespace)
```bash
helm repo add prometheus-community [https://prometheus-community.github.io/helm-charts](https://prometheus-community.github.io/helm-charts)
helm repo update

helm upgrade --install monitoring prometheus-community/kube-prometheus-stack \
  --namespace monitoring --create-namespace \
  -f monitoring-values-grafana.yaml

kubectl apply -f grafana-ingress.yaml
```
Verify Grafana is reachable at `https://gen3-dev.core.wits.ac.za/grafana` (see `Grafana.md`).

---

## 8. Phase 7: Data Dictionary, ETL & Verification

1. **Load Data Dictionary:** Confirm `schema.json` is pushed to `SBIMB/gen3-elwazi` (`main`) and restart `sheepdog`, `peregrine`, `guppy`, and `portal` in order (see `Data_dictionary.md`).
2. **Ingest Metadata & Files:** Run the HPC ETL pipeline (`06_Data_ETL.md`) and bulk file upload (`Data_file_uploads.md`), or restore PostgreSQL from backup (`03_Backup_DR.md`).
3. **Populate Elasticsearch:** Trigger `kubectl create job --from=cronjob/etl-cronjob manual-etl-run -n default` and confirm subject counts match (`67,463`).
4. **Configure Automated Backups:** Immediately enable the daily off-host `pg_dumpall` job and Longhorn Backup Target per `03_Backup_DR.md`.