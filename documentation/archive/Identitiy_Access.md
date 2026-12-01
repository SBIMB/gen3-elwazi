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