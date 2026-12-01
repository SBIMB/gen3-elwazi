
# Gen3 Secrets Generation & Management Guide

This document outlines the procedure for generating, formatting, and encrypting the core cryptographic keys, database credentials, and API tokens required by the Gen3 microservices before deploying the core Helm releases.

## 1. The Secure Offline 

Raw secrets and live credentials must never be committed to the Gen3 repository. All raw secret generation must take place in an isolated, secure directory on the host machine.

1. Create and restrict access to the directory:
```bash
mkdir -p ~/cluster_ops/secrets-raw
chmod 700 ~/cluster_ops/secrets-raw
cd ~/cluster_ops/secrets-raw
```


2. Store your raw credentials, such as your Google OAuth Client ID and Secret, in this offline directory.

## 2. Generating the Core Gen3 Credentials

### A. Microservice Database Credentials (`*-dbcreds`)

The Gen3 microservices need to authenticate against the `gen3-db` PostgreSQL Helm release running in the cluster. Each microservice (Sheepdog, Peregrine, Indexd, Arborist, Metadata) expects a strictly formatted Kubernetes secret containing its database connection string.

For each microservice, you must define the `db_host` (which points to the `gen3-db-postgresql` service), the specific database name, and the password configured during the `gen3-db` Helm deployment.

1. **Create the raw JSON payload** (e.g., for Sheepdog):
```json
{
  "db_host": "gen3-db-postgresql",
  "db_username": "sheepdog",
  "db_password": "<your-secure-postgres-password>",
  "db_database": "sheepdog_db"
}
```


2. **Save this locally** as `sheepdog_creds.json` in your ops. Repeat this process, creating JSON files for `peregrine`, `indexd`, `arborist`, and `metadata`, ensuring the `db_username` and `db_database` match the respective service.

### B. Fence JWT Signing Keys

The `fence` service requires an asymmetric RSA key pair to sign and verify JSON Web Tokens (JWTs) for user sessions. Generate these keys natively using `openssl`:

```bash
# Generate the private key
openssl genrsa -out jwt_private_key.pem 2048

# Extract the public key
openssl rsa -in jwt_private_key.pem -pubout -out jwt_public_key.pem

```

### C. Metadata Service Basic Auth (`metadata-g3auto`)

The Metadata Service (MDS) requires a shared gateway service-account credential for internal API access. This requires two specific values that share a single password: `base64Authz.txt` (used by the `revproxy` basic auth swap) and `ADMIN_LOGINS` (used directly by the MDS application).

**CRITICAL BUG WARNING:** When generating the base64-encoded string for `base64Authz.txt`, ensure no literal quote characters or trailing newlines are baked into the credential string, as this will break the Basic Auth string comparison and result in a 403 Forbidden error.

```bash
# Define your MDS password
MDS_PASSWORD="SuperSecretMDSPassword"

# Create the application-level environment file
echo "ADMIN_LOGINS=[\"admin\", \"$MDS_PASSWORD\"]" > metadata.env

# Generate the clean Base64 auth string for revproxy (no trailing newline)
echo -n "admin:$MDS_PASSWORD" | base64 > base64Authz.txt

```

## 3. Encrypting (Sealing) the Secrets for GitOps

Because raw Kubernetes secrets are merely base64-encoded, they cannot be stored safely in Git. We use `kubeseal`, a client-side utility that uses asymmetric cryptography to encrypt the secrets so only the cluster's controller can read them.

### Step 1: Fetch the Cluster's Public Certificate

Before sealing, fetch the active public certificate from the `sealed-secrets-controller` pod running in the `kube-system` namespace:

```bash
kubeseal --fetch-cert > public-cert.pem

```

### Step 2: Create and Seal the Kubernetes Secrets

For each credential generated in Section 2, create a standard Kubernetes secret locally (without applying it to the cluster), pipe it through `kubeseal`, and output a `SealedSecret` Custom Resource Definition (CRD).

**Example: Sealing the Sheepdog Database Credentials**

```bash
# 1. Create the raw Kubernetes secret locally (dry-run)
kubectl create secret generic sheepdog-dbcreds \
  --from-file=creds.json=sheepdog_creds.json \
  --namespace default \
  --dry-run=client -o yaml > raw-sheepdog-dbcreds.yaml

# 2. Encrypt it using the public certificate
kubeseal --format=yaml --cert=public-cert.pem \
  < raw-sheepdog-dbcreds.yaml > sealed-sheepdog-dbcreds.yaml

```

Repeat this process to generate Sealed Secrets for:

* All other `*-dbcreds` (Peregrine, Indexd, Arborist, Metadata)
* `fence-jwt-keys` (using the `.pem` files)
* `metadata-g3auto` (using `metadata.env` and `base64Authz.txt`)



### Step 3: Clean Up and Commit

Once all `sealed-*.yaml` files are generated, they are cryptographically safe.

1. Move the `sealed-*.yaml` files into your Gen3 Git repository.
2. Run `kubectl apply -f <sealed-secret-file.yaml>` to deploy them to the cluster.
3. Ensure the raw files remain strictly in `~/cluster_ops/secrets-raw`.