#!/usr/bin/env bash
# Installs or updates the mgxrm site in your Azure subscription. Safe to run again: it reuses what already exists.
#
#   ./setup.sh --resource-group mgxrm --location uksouth \
#              --image <registry>/mgxrm-site:1.0.0 --setup-key <key> \
#              --environments environments.json [--allowed-group <group object id>] [--name mgxrm]
#
# Needs the Azure CLI, signed in (az login) to the subscription and tenant to install into, as someone who can
# create resource groups and Entra app registrations. For a private image registry, also set
# REGISTRY_SERVER, REGISTRY_USERNAME and REGISTRY_PASSWORD.
#
# --setup-key is the key from "Get my setup key" in MGCRM's customer app. It's needed once: from then on the site
# renews its own key every day (keys last 7 days), so running the script again doesn't need a new one.
set -euo pipefail

name=mgxrm
location=
group=
image=
environments=
allowed_group=
setup_key=

while [[ $# -gt 0 ]]; do
  case "$1" in
    --name) name=$2; shift 2 ;;
    --location) location=$2; shift 2 ;;
    --resource-group) group=$2; shift 2 ;;
    --image) image=$2; shift 2 ;;
    --environments) environments=$2; shift 2 ;;
    --allowed-group) allowed_group=$2; shift 2 ;;
    --setup-key) setup_key=$2; shift 2 ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

for required in group location image environments setup_key; do
  [[ -n "${!required}" ]] || { echo "Missing --${required//_/-}. See the top of this script." >&2; exit 1; }
done
[[ -f "$environments" ]] || { echo "No such file: $environments" >&2; exit 1; }

here=$(cd "$(dirname "$0")" && pwd)
template="$here/main.bicep"
registry=(registryServer="${REGISTRY_SERVER:-}" registryUsername="${REGISTRY_USERNAME:-}" registryPassword="${REGISTRY_PASSWORD:-}")

echo "Subscription: $(az account show --query '[name, id]' -o tsv | paste -sd ' ' -)"

echo "1/5 Resource group $group"
az group create --name "$group" --location "$location" --output none

echo "2/5 Managed identity and Container Apps environment"
read -r site identity_client identity_principal tenant < <(az deployment group create \
  --resource-group "$group" --name "$name-base" --template-file "$template" \
  --parameters name="$name" deployApp=false \
  --query '[properties.outputs.siteUrl.value, properties.outputs.managedIdentityClientId.value, properties.outputs.managedIdentityPrincipalId.value, properties.outputs.tenantId.value]' \
  -o tsv | paste -sd ' ' -)
[[ -n "${tenant:-}" ]] || { echo "The first deployment failed; see the error above." >&2; exit 1; }

app_id() { az ad app list --display-name "$1" --query '[0].appId' -o tsv; }

ensure_principal() {
  az ad sp show --id "$1" --output none 2>/dev/null || az ad sp create --id "$1" --output none
}

echo "3/5 App registration for reading Dataverse: $name Dataverse reader"
reader=$(app_id "$name Dataverse reader")
[[ -n "$reader" ]] || reader=$(az ad app create --display-name "$name Dataverse reader" --sign-in-audience AzureADMyOrg --query appId -o tsv)
ensure_principal "$reader"
credential=$(printf '{"name":"%s-managed-identity","issuer":"https://login.microsoftonline.com/%s/v2.0","subject":"%s","audiences":["api://AzureADTokenExchange"]}' \
  "$name" "$tenant" "$identity_principal")
az ad app federated-credential delete --id "$reader" --federated-credential-id "$name-managed-identity" --output none 2>/dev/null || true
az ad app federated-credential create --id "$reader" --parameters "$credential" --output none

echo "4/5 App registration for signing in: $name sign-in"
signin=$(app_id "$name sign-in")
[[ -n "$signin" ]] || signin=$(az ad app create --display-name "$name sign-in" --sign-in-audience AzureADMyOrg --query appId -o tsv)
az ad app update --id "$signin" --web-redirect-uris "$site/signin-oidc" --enable-id-token-issuance true \
  --set groupMembershipClaims="$([[ -n "$allowed_group" ]] && echo SecurityGroup || echo None)"
ensure_principal "$signin"

echo "5/5 Site"
az deployment group create \
  --resource-group "$group" --name "$name-site" --template-file "$template" \
  --parameters name="$name" deployApp=true image="$image" \
    dataverseAppClientId="$reader" signInClientId="$signin" allowedGroupId="$allowed_group" licenceKey="$setup_key" \
    environments=@"$environments" "${registry[@]}" \
  --output none

cat <<EOF

Done. The site is at $site

Two steps left, in each Dataverse environment listed in $environments:
  1. Import the read-only role: make.powerapps.com > (environment) > Solutions > Import solution
     > MgxrmViewer_managed.zip from this kit. It adds the security role MGXRM Viewer: Read only, no write of any kind.
  2. Power Platform admin center > Environments > (environment) > Settings > Users + permissions > Application users
     > New app user > add the app "$name Dataverse reader" (client id $reader)
     > business unit: the root one > security role: MGXRM Viewer.

Then open the site and use Read check to confirm it can read everything it needs.
EOF
