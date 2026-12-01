# Startup & Access Checklist

This checklist ensures a new researcher or engineer has the institutional approvals, authentication, RBAC policies, and CLI tooling needed to work with the MADIVA Gen3 platform.

## 1. Institutional & Infrastructure Prerequisites

* **Wits Email Account:** Active `@wits.ac.za` or `@students.wits.ac.za` Google Workspace account, to ensure access to the portal.
* **VPN Access:** Required when off-campus to reach `146.141.240.78` (`gen3-dev.core.wits.ac.za`).
* **SBIMB Cluster & HPC Access (Engineers / ETL Operators):** Complete the onboarding process with the SBIMB cluster admin ([Wits Core Cluster User Guide](http://grid.core.wits.ac.za/user.pdf)) to obtain:
  * SSH and `kubectl` access to `gen3-dev` (with a personal `~/.kube/config`, `chmod 600`).
  * SLURM access for running cohort ETL and bulk upload jobs.
  * Collaborator access to the `SBIMB/gen3-elwazi` GitHub repository.
* **MADIVA Database Access (Data Stewards Only):** Request explicit read authorisation for the `madiva` PostgreSQL database before extracting raw TSVs (strictly access-controlled). Obtain these permissions through the cluster manager or necessary database managers.

## 2. Platform Authentication (Fence)

* **Initial Login:** Navigate to [https://gen3-dev.core.wits.ac.za](https://gen3-dev.core.wits.ac.za) and click **Login with Google** at least once. This registers the account in the Fence database.

## 3. Platform Authorisation (Arborist)

* **Update `user.yaml`:** The cluster administrator adds the user's Wits email to `~/cluster_ops/user.yaml` (see `05_Identity_Access.md`).
* **Assign Policies:** Map the user to the required operational policies (e.g., `mds_admin`, `data_upload`, `workspace`) and project resources (`/programs/MADIVA/projects/Agincourt` or `/programs/MADIVA/projects/Nairobi`).
* **Sync Policies to Arborist:** Delete the previous completed job, apply the manifest, and confirm success in the job's logs:

```bash
kubectl delete job useryaml -n default
kubectl apply -f useryaml-job.yaml
kubectl logs job/useryaml -n default
```

## 4. CLI Tooling (Data Uploaders Only)

* **Generate API Key:** Log into the portal, open the **Profile** page, click **Create API Key**, and download `credentials.json`.
* **Configure `gen3-client`:** Register a local profile pointing to `gen3-dev`:

```bash
gen3-client configure \
  --profile=madiva \
  --cred=credentials.json \
  --apiendpoint=https://gen3-dev.core.wits.ac.za
```