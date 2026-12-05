#!/usr/bin/env bash
# Installs or updates the mgxrm site in your Azure subscription. Safe to run again: it reuses what already exists.
# Most people run install.sh, which asks for the values and calls this. To call it directly:
#
#   ./setup.sh --resource-group mgxrm --location uksouth --environments environments.json \
#              [--setup-key <key>] [--allowed-group <group object id>] [--image <image>] [--name mgxrm] \
#              [--cpu <vCPU>] [--memory <GiB>Gi] [--always-on | --can-sleep]
#
# Needs the Azure CLI, signed in (az login) to the subscription and tenant to install into, as someone who can
# create resource groups and Entra app registrations. For a private image registry, also set
# REGISTRY_SERVER, REGISTRY_USERNAME and REGISTRY_PASSWORD the first time. Running it again keeps the site's
# registry login; set them again only to replace the login.
#
# --image defaults to the image named in this kit's IMAGE file, so an upgrade is: download the new kit, run again.
# --setup-key is the key from "Get my setup key" in MGCRM's customer app. It's needed on the first install only: from
# then on the site renews its own key every day (keys last 7 days), and running the script again keeps its key.
#
# --cpu and --memory size the site's one container: 0.25 to 2 vCPU in steps of 0.25, with twice as many GiB of memory
# (0.5 and 1Gi, 1 and 2Gi, up to 2 and 4Gi). Give one and the other follows. --always-on keeps it awake (no wait after a
# quiet spell); --can-sleep lets it sleep again. A first install without them gets 0.5 vCPU, 1Gi and can sleep; running
# the script again without them keeps the size the site has, including one set in the Azure portal.
set -euo pipefail

name=mgxrm
location=
group=
image=
environments=
allowed_group=
setup_key=
cpu=
memory=
min_replicas=

while [[ $# -gt 0 ]]; do
  case "$1" in
    --name) name=$2; shift 2 ;;
    --location) location=$2; shift 2 ;;
    --resource-group) group=$2; shift 2 ;;
    --image) image=$2; shift 2 ;;
    --environments) environments=$2; shift 2 ;;
    --allowed-group) allowed_group=$2; shift 2 ;;
    --setup-key) setup_key=$2; shift 2 ;;
    --cpu) cpu=$2; shift 2 ;;
    --memory) memory=$2; shift 2 ;;
    --always-on) min_replicas=1; shift ;;
    --can-sleep) min_replicas=0; shift ;;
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

# Size: a consumption-only Container Apps environment, as this kit makes, takes 0.25 to 2 vCPU in steps of 0.25 with
# twice as many GiB of memory. Checked here, before anything is deployed.
size_rule="Sizes are 0.25 to 2 vCPU in steps of 0.25, with twice as many GiB of memory: 0.5 and 1Gi, 1 and 2Gi, 1.5 and 3Gi, 2 and 4Gi."
number='^[0-9]+(\.[0-9]+)?$'
check_size() {   # check_size <cpu> <memory> <where they came from>: prints "cpu memory", normalised (1.0 -> 1, 2 -> 2Gi)
  local c=$1 m=${2%Gi}
  [[ $c =~ $number && $m =~ $number ]] || { echo "$3: CPU '$1' and memory '$2' aren't sizes. $size_rule" >&2; return 1; }
  awk -v c="$c" -v m="$m" 'BEGIN { exit !(c >= 0.25 && c <= 2 && c * 4 == int(c * 4) && m == c * 2) }' ||
    { echo "$3: $1 vCPU with $2 memory isn't a size the site's Container Apps environment allows. $size_rule" >&2; return 1; }
  awk -v c="$c" -v m="$m" 'BEGIN { printf "%g %gGi\n", c, m }'
}
# Give one and the other follows
[[ -z $cpu || -n $memory || ! $cpu =~ $number ]] || memory=$(awk -v c="$cpu" 'BEGIN { printf "%gGi", c * 2 }')
[[ -z $memory || -n $cpu || ! ${memory%Gi} =~ $number ]] || cpu=$(awk -v m="${memory%Gi}" 'BEGIN { printf "%g", m / 2 }')
if [[ -n $cpu ]]; then read -r cpu memory < <(check_size "$cpu" "$memory" "--cpu and --memory") || exit 1; fi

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

# Size on a rerun: whatever the site has now, unless the options say otherwise, so a size set in the Azure portal or with
# az containerapp update isn't put back to the default. A first install gets 0.5 vCPU, 1Gi, and can sleep.
if [[ ( -z $cpu || -z $min_replicas ) && $group_exists == true ]]; then
  current=$(az containerapp list --resource-group "$group" \
    --query "[?name=='$name'] | [0].properties.template.[containers[0].resources.cpu, containers[0].resources.memory, scale.minReplicas]" -o tsv)
  read -r site_cpu site_memory site_min <<<"$(paste -sd ' ' - <<<"$current")"
  if [[ -z $cpu && -n ${site_cpu:-} && $site_cpu != None ]]; then
    read -r cpu memory < <(check_size "$site_cpu" "$site_memory" "The site's current size") || exit 1
    echo "Size: keeping the site's $cpu vCPU and $memory"
  fi
  [[ -n $min_replicas || ! ${site_min:-} =~ ^[0-9]+$ ]] || min_replicas=$(( site_min > 0 ? 1 : 0 ))
fi
cpu=${cpu:-0.5}
memory=${memory:-1Gi}
min_replicas=${min_replicas:-0}
echo "Size: $cpu vCPU, $memory memory, $( (( min_replicas )) && echo "always on" || echo "sleeps when unused")"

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
    environments=@"$environments" "${registry[@]}" cpu="$cpu" memory="$memory" minReplicas="$min_replicas" \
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
