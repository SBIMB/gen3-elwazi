# Startup Checklist
This checklist guarantees a new researcher or engineer has the necessary permissions they need to interact with the platform.

1. Institutional Prerequisites

* Wits Email Account: Must possess an active @wits.ac.za or @students.wits.ac.za Google Workspace account.

* VPN Access: (If external to the campus) Must have the Wits VPN active to reach the 146.141.240.78 IP address.

* Cluster Access: (If making changes to the deployment) Confer with the SBIMB cluster admin and go through the necessary onboarding process as described by [http://grid.core.wits.ac.za/user.pdf].


2. Platform Authentication (Fence)

* Initial Login: The user must navigate to [https://gen3-dev.core.wits.ac.za](https://gen3-dev.core.wits.ac.za) and click "Login with Google" at least once. This registers their email in the Fence database.

3. Platform Authorisation (Arborist)

* Add to user.yaml: The cluster administrator must add the user's email to ~/gen3-elwazi/gen3/values.yaml (under the usersync / users block).

* Assign Policies: Grant the appropriate project-level access (e.g., MADIVA-Agincourt-reader, workspace-user, or data-uploader).

* Sync the Database: The administrator must apply the changes and execute the usersync job:

``` bash
kubectl apply -f useryaml-job.yaml
Verification: Run kubectl logs -l app=arborist -n default --tail 50. 
```
The output will confirm the new policies were written to the Arborist database.


4. Tooling (For Data Uploaders only)

* API Key Generation: The user must log into the portal, navigate to the Profile page, and generate a credentials.json file.

* Gen3-Client Configuration: The user must configure the CLI tool using their downloaded API key.

```Bash
gen3-client configure --profile=wits-researcher --cred=credentials.json --apiendpoint=https://gen3-dev.core.wits.ac.za
```