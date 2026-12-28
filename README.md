# Azure App Service learning project

A small Flask app deployed to Linux Azure App Service. Terraform manages the
app infrastructure, an Azure Storage blob holds its state, and a manually
started GitHub Actions workflow authenticates to Azure using OpenID Connect
(OIDC), without a stored Azure client secret.

**Nothing is deployed by cloning this repository.** The setup below creates
billable resources and changes Azure and GitHub configuration. Choose a
subscription you are authorized to use and approve those changes first.

## What is here

- `app/`: Python application; `/health` returns JSON.
- `infra/bootstrap/`: a separate Terraform root for the state resource group
  and storage account. Its own state remains local.
- `infra/app/`: App Service plan and web app, with remote Azure Blob state.
- `.github/workflows/ci.yml`: tests and offline Terraform validation on pushes
  and pull requests.
- `.github/workflows/deploy.yml`: manual deployment from `main`, gated by the
  `production` GitHub environment.

This is a learning reference, not a production security baseline. The app is
public, has no authentication and does not store data. The storage account has
a public network endpoint but requires Microsoft Entra authorization for blob
access. Review network policies and security requirements before real use.

## Prerequisites and costs

1. Select a personal Azure account, subscription and tenant you are permitted
   to use. To explore a personal account,
   see [Azure free account](https://azure.microsoft.com/free/). Eligibility,
   identity/payment verification, credits, service limits, and regional
   availability vary. A free account is not proof this deployment is free.
2. Install [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli),
   [Terraform](https://developer.hashicorp.com/terraform/install) 1.7 or later,
   Python 3.12, Git, and `zip`. You need rights to create resources, register
   an Entra application and service principal, and assign Azure roles.
   Subscription policies can restrict any of these.
3. Use a GitHub repository where you can configure Actions, repository variables
   and the `production` environment. Protect `main` and restrict deployment to
   that branch and trusted reviewers where your GitHub plan supports it.

The default App Service plan is **B1**, which is billable; Storage, transactions,
retained versions, network usage, and other services may also cost money. Check
[App Service pricing](https://azure.microsoft.com/pricing/details/app-service/linux/)
and the [Azure pricing calculator](https://azure.microsoft.com/pricing/calculator/)
for your region and subscription. Configure a budget and alerts, monitor actual
cost, and destroy resources when finished. Budgets do not cap charges. F1 may
be available in some regions/subscriptions, but is not assumed here.

## Run locally

```bash
python3.12 -m venv .venv
source .venv/bin/activate
pip install -r app/requirements.txt
python -m unittest discover -s tests -v
python app/app.py
```

Visit <http://127.0.0.1:8000/> and <http://127.0.0.1:8000/health>.
Press Ctrl+C to stop the server. Never enable Flask's debug server in production.

## 1. Select the account

These commands are examples for a Bash shell. Use only a personal account and
an approved personal subscription for this project. The separate Azure CLI
profile below avoids changing your default CLI profile. Replace **every**
placeholder and keep the same shell for the setup steps. Do not copy real
values into Git.

```bash
export AZURE_CONFIG_DIR="$HOME/.azure-learning"
az login
az account list -o table
export SUBSCRIPTION_ID="<your-approved-subscription-id>"
export TENANT_ID="<your-tenant-id>"
az account set --subscription "$SUBSCRIPTION_ID"
az account show --query '{account:user.name,name:name,id:id,tenantId:tenantId,state:state}' -o json
```

Confirm the displayed account is personal, the subscription is enabled and
approved, and the tenant is intended before proceeding. `TENANT_ID` must match
the subscription's tenant. Permission to create resources, assign roles and
register an application must be checked separately. The commands below use
`eastus` as an example; confirm SKU availability in your chosen region.

```bash
export LOCATION="eastus"
export STATE_RG="rg-tfstate-learning"
export STATE_ACCOUNT="<globally-unique-3-to-24-lowercase-letters-and-digits>"
export STATE_CONTAINER="tfstate"
export APP_RG="rg-app-learning"
export APP_NAME="<globally-unique-app-service-name-up-to-55-characters>"
export GITHUB_REPOSITORY="<github-owner>/<repository>"
```

Both Terraform roots disable automatic Azure resource provider registration so
the app's resource-group-scoped deployment identity does not need
subscription-wide registration rights. Before bootstrap, check that
`Microsoft.Storage` and `Microsoft.Web` are registered in the selected
subscription:

```bash
az provider show --namespace Microsoft.Storage --query registrationState -o tsv
az provider show --namespace Microsoft.Web --query registrationState -o tsv
```

If either is not `Registered`, an authorized subscription administrator must
register the missing provider and wait for registration to finish. Registration
changes the subscription, so obtain approval before running either command:

```bash
az provider register --namespace Microsoft.Storage --wait
az provider register --namespace Microsoft.Web --wait
```

Use only the command for each missing provider. If registration is restricted,
ask your administrator rather than granting broader rights to the deployment
identity. See [Azure resource providers](https://learn.microsoft.com/azure/azure-resource-manager/management/resource-providers-and-types).

## 2. Bootstrap remote state

This root deliberately uses **local** Terraform state to avoid a circular
dependency. Keep `infra/bootstrap/terraform.tfstate` and its backups in
secure, access-controlled storage; losing them makes future management and
cleanup harder. State can contain sensitive data. It is gitignored, not
encrypted by Git, and must never be committed. Back up the entire bootstrap
state securely; Terraform's state recovery/import procedures are needed if it is
lost. The app state is separate and stored in Azure Blob Storage.

```bash
export TF_VAR_subscription_id="$SUBSCRIPTION_ID"
export TF_VAR_location="$LOCATION"
export TF_VAR_state_resource_group_name="$STATE_RG"
export TF_VAR_state_storage_account_name="$STATE_ACCOUNT"
terraform -chdir=infra/bootstrap init
terraform -chdir=infra/bootstrap plan -out=bootstrap.tfplan
terraform -chdir=infra/bootstrap apply bootstrap.tfplan
```

Review the plan before applying. Saved plans may contain sensitive values and
are gitignored. Bootstrap enables blob versioning and a seven-day blob delete
retention policy for recovery. Storage charges can continue while versions or
deleted blobs are retained. The storage account disables access keys; access
uses Entra ID instead. The bootstrap provider disables its storage data-plane
availability checks, which would otherwise run before the blob data role can
be granted. Blob versioning and retention remain managed through Azure's
management plane. This setting also means the bootstrap root cannot manage
storage account `queue_properties` or `static_website` blocks.

Grant your signed-in user **Storage Blob Data Contributor** on the storage
account, then create the container. This role assignment requires appropriate
role-assignment permissions and may take time to propagate. The example uses
the signed-in user's object ID; ask an administrator if you cannot grant it.

```bash
export STATE_ID=$(az storage account show --resource-group "$STATE_RG" --name "$STATE_ACCOUNT" --query id -o tsv)
export USER_OBJECT_ID=$(az ad signed-in-user show --query id -o tsv)
az role assignment create --assignee-object-id "$USER_OBJECT_ID" \
  --assignee-principal-type User --role "Storage Blob Data Contributor" --scope "$STATE_ID"
az storage container create --account-name "$STATE_ACCOUNT" \
  --name "$STATE_CONTAINER" --auth-mode login
```

Create a dedicated resource group for the app. It is intentionally outside
the app Terraform state so that the deployment identity can be scoped to this
group rather than the whole subscription.

```bash
az group create --name "$APP_RG" --location "$LOCATION"
```

## 3. Configure GitHub OIDC

Create an Entra application and service principal dedicated to this project.
The federated credential below trusts only the named repository's
`production` environment. A repository/environment rename requires updating
the credential. Protect the environment: the OIDC subject identifies the
environment, not the branch, and anyone able to alter workflows or deployment
rules could otherwise use its identity. Use required reviewers and deployment
branch restrictions when available; understand your GitHub plan's limitations.

```bash
export CLIENT_ID=$(az ad app create --display-name "github-azure-learning" --query appId -o tsv)
export SP_OBJECT_ID=$(az ad sp create --id "$CLIENT_ID" --query id -o tsv)
az ad app federated-credential create --id "$CLIENT_ID" --parameters \
  "{\"name\":\"github-production\",\"issuer\":\"https://token.actions.githubusercontent.com\",\"subject\":\"repo:${GITHUB_REPOSITORY}:environment:production\",\"audiences\":[\"api://AzureADTokenExchange\"]}"
export APP_RG_ID=$(az group show --name "$APP_RG" --query id -o tsv)
az role assignment create --assignee-object-id "$SP_OBJECT_ID" \
  --assignee-principal-type ServicePrincipal --role Contributor --scope "$APP_RG_ID"
export CONTAINER_ID="$STATE_ID/blobServices/default/containers/$STATE_CONTAINER"
az role assignment create --assignee-object-id "$SP_OBJECT_ID" \
  --assignee-principal-type ServicePrincipal --role "Storage Blob Data Contributor" --scope "$CONTAINER_ID"
```

These role grants are powerful within their scopes. The Contributor role can
change resources in the app group; Blob Data Contributor can read, alter, and
delete state. Do not use a shared resource group or state container. Role
assignments may take several minutes to propagate. Assigning roles and creating
the application can require an administrator; do not broaden permissions to
work around an authorization failure.

In GitHub, create the `production` environment and configure its protection
rules. Add these **environment variables** under that environment (not secrets):

| Variable | Value |
| --- | --- |
| `AZURE_CLIENT_ID` | Entra application/client ID (`CLIENT_ID`) |
| `AZURE_TENANT_ID` | Selected tenant ID |
| `AZURE_SUBSCRIPTION_ID` | Selected subscription ID |
| `AZURE_APP_RESOURCE_GROUP` | App resource group name |
| `AZURE_APP_NAME` | Globally unique web app name |
| `AZURE_STATE_RESOURCE_GROUP` | State resource group name |
| `AZURE_STATE_STORAGE_ACCOUNT` | State storage account name |
| `AZURE_STATE_CONTAINER` | State container name |

These identifiers are not passwords, but treat the repository and deployment
environment as privileged. No Azure client secret, storage key, or publish
profile is needed. FTP and SCM basic publishing authentication are disabled;
`az webapp deploy` uses Entra authentication (Azure CLI 2.48.1 or later).

## 4. Review and deploy

For a local plan, authenticate with Azure CLI as the selected user, who also
needs permission to manage the app resource group and access the state blob:

```bash
export ARM_USE_AZUREAD=true
export TF_VAR_app_resource_group_name="$APP_RG"
export TF_VAR_app_name="$APP_NAME"
terraform -chdir=infra/app init \
  -backend-config="resource_group_name=$STATE_RG" \
  -backend-config="storage_account_name=$STATE_ACCOUNT" \
  -backend-config="container_name=$STATE_CONTAINER" \
  -backend-config="key=app.terraform.tfstate"
terraform -chdir=infra/app plan
```

The default SKU is B1; set `TF_VAR_sku_name` locally to experiment. The GitHub
workflow uses the default B1. The backend uses Azure Blob leases for state
locking; do not disable locking or manually edit the blob. Avoid parallel
local and CI changes, and use distinct state keys for distinct deployments.
The backend configuration is cached locally under `.terraform/`; it must not
contain secrets. Azure Blob versions aid recovery, but restoring an old version
can cause drift: stop all Terraform runs and inspect the state before recovery.

Push the project to the intended repository's protected `main` branch. In
**Actions → Deploy to Azure → Run workflow**, select `main`. The environment
gate is evaluated **before** the workflow creates its plan; after approval the
job automatically applies that plan and deploys a ZIP using Azure CLI. Review a
local plan before dispatch, noting the workflow's plan can differ if state or
configuration changes. The workflow serializes its own deployments, not local
Terraform runs. Inspect its log and open the output URL and `/health` after it
finishes. App Service builds dependencies remotely from `requirements.txt`;
startup can take time. CI validation does not deploy.

For stronger change control, use a separate plan/review/apply pipeline with
protected artifacts rather than relying on this simple manual workflow.

## 5. Cleanup

Cleanup permanently deletes the app and its state. Stop all deployments first.
While retaining the same configuration, account and environment variables:

```bash
terraform -chdir=infra/app plan -destroy
terraform -chdir=infra/app destroy
az group delete --name "$APP_RG" --yes
terraform -chdir=infra/bootstrap plan -destroy
terraform -chdir=infra/bootstrap destroy
```

Review each plan. Ensure the resource groups contain only resources you intend
to remove; deleting a resource group deletes everything in it. Bootstrap
destruction removes the state account, container and any blob versions.
If Azure retention or policy prevents deletion, resolve that explicitly and
check for remaining charges. Delete the dedicated Entra application and its
service principal with `az ad app delete --id "$CLIENT_ID"` after verifying
the ID; remove any remaining role assignments and GitHub environment variables
and protection settings if no longer needed. Keep or securely dispose of local
bootstrap state and plans according to your retention needs.

## Troubleshooting

- **403 on backend/container:** verify the selected tenant/subscription, Entra
  blob role scope and propagation, and network access. Management-plane
  Contributor alone does not grant blob data access.
- **OIDC login fails:** verify the application/client ID, tenant, repository
  spelling, `production` environment subject, audience and deployment rules.
- **Resource provider not registered:** check `Microsoft.Storage` and
  `Microsoft.Web` in the selected subscription and request administrator
  registration if needed; Terraform does not register them automatically.
- **Quota, SKU or name errors:** App Service names and storage account names are
  globally unique; region, plan quotas and policies vary by subscription.
- **App does not start:** inspect App Service deployment and application logs,
  the Python runtime, and the gunicorn startup command. A successful Terraform
  apply alone does not prove that the application deployed successfully.
