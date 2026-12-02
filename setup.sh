#!/usr/bin/env bash
# Installs or updates the mgxrm site in your Azure subscription. Safe to run again: it reuses what already exists.
# Most people run install.sh, which asks for the values and calls this. To call it directly:
#
#   ./setup.sh --resource-group mgxrm --location uksouth --environments environments.json \
#              [--setup-key <key>] [--allowed-group <group object id>] [--image <image>] [--name mgxrm]
#
# Needs the Azure CLI, signed in (az login) to the subscription and tenant to install into, as someone who can
# create resource groups and Entra app registrations. For a private image registry, also set
# REGISTRY_SERVER, REGISTRY_USERNAME and REGISTRY_PASSWORD the first time. Running it again keeps the site's
# registry login; set them again only to replace the login.
#
# --image defaults to the image named in this kit's IMAGE file, so an upgrade is: download the new kit, run again.
# --setup-key is the key from "Get my setup key" in MGCRM's customer app. It's needed on the first install only: from
# then on the site renews its own key every day (keys last 7 days), and running the script again keeps its key.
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

here=$(cd "$(dirname "$0")" && pwd)
template="$here/main.bicep"
[[ -n "$image" || ! -f "$here/IMAGE" ]] || image=$(tr -d '[:space:]' <"$here/IMAGE")

for required in group location image environments; do
  [[ -n "${!required}" ]] || { echo "Missing --${required//_/-}. See the top of this script." >&2; exit 1; }
done
[[ -f "$environments" ]] || { echo "No such file: $environments" >&2; exit 1; }
guid='^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$'
[[ -z "$allowed_group" || "$allowed_group" =~ $guid ]] || { echo "--allowed-group must be the group's Object ID, e.g. 3f2b8c1e-5d4a-4f6b-9c7e-2a1d0e9f8b7c" >&2; exit 1; }

echo "Subscription: $(az account show --query '[name, id]' -o tsv | paste -sd ' ' -)"
echo "Image: $image"
group_exists=$(az group exists --name "$group")

# Licence key: the setup key on a first install; on a rerun without one, the key the site already has (it renews
# itself from that, even once it has ended).
if [[ -z "$setup_key" && $group_exists == true ]]; then
  setup_key=$(az containerapp list --resource-group "$group" \
    --query "[?name=='$name'] | [0].properties.template.containers[0].env[?name=='Licence__Key'] | [0].value" -o tsv)
  [[ -z "$setup_key" ]] || echo "Licence: keeping the site's key"
fi
[[ -n "$setup_key" ]] || { echo "Missing the setup key: get it from MGCRM's customer app (open your licence > Get my setup key)." >&2; exit 1; }

# Registry login: the REGISTRY_* settings when given (first install, or new ones from MGCRM); otherwise the login the
# site already has, so an upgrade needs only a new --image. Without one, Azure couldn't pull a private image.
registry_server=${REGISTRY_SERVER:-}
registry_username=${REGISTRY_USERNAME:-}
registry_password=${REGISTRY_PASSWORD:-}
given=$(( ${#registry_server} > 0 ))$(( ${#registry_username} > 0 ))$(( ${#registry_password} > 0 ))
if [[ $given == 000 ]]; then
  # Only "no site yet" counts as no login: any other error (sign-in, network, rights) stops the script.
  existing=
  if [[ $group_exists == true ]]; then
    existing=$(az containerapp list --resource-group "$group" \
      --query "[?name=='$name'] | [0].properties.configuration.registries[0].[server, username]" -o tsv)
    existing=$(paste -sd ' ' - <<<"$existing")
  fi
  if [[ -n "${existing// /}" ]]; then
    read -r registry_server registry_username <<<"$existing"
    [[ "${image%%/*}" == "$registry_server" ]] || { echo "The site's registry login is for $registry_server, but $image isn't. Set REGISTRY_SERVER, REGISTRY_USERNAME and REGISTRY_PASSWORD for its registry." >&2; exit 1; }
    registry_password=$(az containerapp secret show --name "$name" --resource-group "$group" \
      --secret-name registry-password --query value -o tsv)
    [[ -n "$registry_password" ]] || { echo "Couldn't read the site's registry password. Set REGISTRY_SERVER, REGISTRY_USERNAME and REGISTRY_PASSWORD." >&2; exit 1; }
    echo "Registry: keeping the site's login to $registry_server as $registry_username"
  elif [[ "${image%%/*}" == *.azurecr.io ]]; then
    echo "$image is in a private registry. Set REGISTRY_SERVER, REGISTRY_USERNAME and REGISTRY_PASSWORD from your licence." >&2
    exit 1
  fi
elif [[ $given != 111 ]]; then
  echo "Set all three of REGISTRY_SERVER, REGISTRY_USERNAME and REGISTRY_PASSWORD, or none to keep the site's login." >&2
  exit 1
fi

# A site installed before #2165 kept its allowed group in its own settings (Entra__AllowedGroupId), which this version
# no longer reads. Carry that group over to Entra, so an upgrade without --allowed-group doesn't open the site up.
if [[ -z "$allowed_group" && $group_exists == true ]]; then
  allowed_group=$(az containerapp list --resource-group "$group" \
    --query "[?name=='$name'] | [0].properties.template.containers[0].env[?name=='Entra__AllowedGroupId'] | [0].value" -o tsv)
  [[ -z "$allowed_group" ]] || echo "Access: the site was limited to group $allowed_group; Entra keeps it that way from now on"
fi
registry=(registryServer="$registry_server" registryUsername="$registry_username" registryPassword="$registry_password")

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
  --set groupMembershipClaims=None
ensure_principal "$signin"

# Entra decides who may sign in (#2165): the allowed group is assigned to the sign-in app, then Assignment required is
# switched on, so nobody else gets past Entra's sign-in. Without --allowed-group, access is left as it is: anyone in
# the tenant on a first install, or whatever an admin has set since.
if [[ -n "$allowed_group" ]]; then
  signin_sp=$(az ad sp show --id "$signin" --query id -o tsv)
  graph=https://graph.microsoft.com/v1.0/servicePrincipals/$signin_sp/appRoleAssignedTo
  counts=$(az rest --method GET --url "$graph?\$top=999" \
    --query "[length(value[?principalId=='$allowed_group']), length(value[?principalId!='$allowed_group'])]" -o tsv)
  read -r assigned others <<<"$(paste -sd ' ' - <<<"$counts")"
  [[ "$assigned" =~ ^[0-9]+$ && "$others" =~ ^[0-9]+$ ]] || { echo "Couldn't read who has access to \"$name sign-in\"." >&2; exit 1; }
  if [[ $assigned == 0 ]]; then
    body=$(printf '{"principalId":"%s","resourceId":"%s","appRoleId":"00000000-0000-0000-0000-000000000000"}' \
      "$allowed_group" "$signin_sp")
    # A sign-in app created a moment ago can take a little while to reach the rest of Entra, so try a few times.
    for attempt in 1 2 3 0; do
      (( attempt )) || {
        echo "Couldn't give group $allowed_group access to \"$name sign-in\" (see the error above). For example:" >&2
        echo "  - your tenant has no Microsoft Entra ID P1 or P2, which assigning a group needs. Leave out --allowed-group" >&2
        echo "    and assign people one by one: see \"Who can use the site\" in README.md;" >&2
        echo "  - you can't assign users and groups to applications (the Application Administrator role can)." >&2
        echo "Nobody has been locked out." >&2
        exit 1
      }
      az rest --method POST --url "$graph" --body "$body" --output none && break
      (( attempt == 3 )) || sleep "${SETUP_RETRY_SECONDS:-15}"
    done
  fi
  az ad sp update --id "$signin_sp" --set appRoleAssignmentRequired=true
  echo "    Only people assigned to \"$name sign-in\" in Entra can sign in; group $allowed_group is assigned."
  (( others == 0 )) || echo "    $others other user(s) or group(s) are assigned too. Remove any that shouldn't have access: Entra admin center > Enterprise apps > $name sign-in > Users and groups."
fi

echo "5/5 Site"
az deployment group create \
  --resource-group "$group" --name "$name-site" --template-file "$template" \
  --parameters name="$name" deployApp=true image="$image" \
    dataverseAppClientId="$reader" signInClientId="$signin" licenceKey="$setup_key" \
    environments=@"$environments" "${registry[@]}" \
  --output none

cat <<EOF

Done. The site is at $site

Two steps left, in each Dataverse environment listed in $environments:
  1. Create the read-only security role MGXRM Viewer: Read at Organization on the tables listed under
     "The read-only role" in README.md, and nothing else.
  2. Power Platform admin center > Environments > (environment) > Settings > Users + permissions > Application users
     > New app user > add the app "$name Dataverse reader" (client id $reader)
     > business unit: the root one > security role: MGXRM Viewer.

Then open the site and use Read check to confirm it can read everything it needs.
EOF
