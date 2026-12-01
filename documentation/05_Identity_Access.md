# MADIVA Gen3 Identity & Access Configuration

This document defines the authentication provider (Fence) and role-based access control (Arborist) securing the `gen3-dev` portal.

## 1. Production Authentication (Google OAuth via Fence)

The cluster uses Google OAuth 2.0 as the sole Identity Provider (IdP) for Wits institutional accounts (`@wits.ac.za` and `@students.wits.ac.za`).

* **Configuration:** The `fence` module is configured in `gen3/values.yaml` with `idp: google`.
* **Credentials:** The Google Client ID and Client Secret are stored as standard Kubernetes `Opaque` secrets (backed up in the encrypted off-host vault; see `03_Backup_DR.md`) and injected into the Fence pods.
* **First-Time Login:** Users must log into `https://gen3-dev.core.wits.ac.za` via Google at least once to register their account in Fence before generating API keys (`credentials.json`).

## 2. Role-Based Access Control (Arborist & `user.yaml`)

While Fence authenticates identity, **Arborist** enforces authorisation on every request via `revproxy`'s internal `/gen3-authz` check. Permissions are defined in `user.yaml` (stored locally in `~/cluster_ops/user.yaml`).

* **Core Policies & Roles:**
  * `mds_admin` — Metadata Service write access (required for Discovery page BibTeX ingestion via `bibtex_gen.py`).
  * `data_upload` — File upload and manifest ingestion permissions.
  * `workspace` — JupyterLab workspace access via Hatchery.
* **Resource Mapping:** Institutional email addresses are mapped to project-level resources such as `/programs/MADIVA/projects/Agincourt` and `/programs/MADIVA/projects/Nairobi`.

### Common `user.yaml` Pitfalls
* Keep `mds_gateway` as a **top-level sibling** of `services` under `resources:` (nesting it under `services` breaks `/mds_gateway` policy matching and causes 403s).
* Place `permissions:` blocks strictly under `roles:`, never under `policies:`.

## 3. Applying Policy Updates (`useryaml` Job)

Editing `user.yaml` does not automatically update the running cluster, and restarting Arborist pods alone will not sync it. Apply updates by replacing and re-running the `useryaml` Kubernetes Job:

```bash
# 1. Remove the previous completed Job (Kubernetes will reject re-applying an existing Job name)
kubectl delete job useryaml -n default --ignore-not-found

# 2. Run the sync Job
kubectl apply -f useryaml-job.yaml

# 3. Verify the sync succeeded from the Job pod logs
kubectl logs job/useryaml -n default 