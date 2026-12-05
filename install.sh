#!/usr/bin/env bash
# Installs or upgrades Visual Utils in your Azure subscription.
#
#   1. Fill in the values below and save this file.
#   2. Sign in to Azure: az login (in Azure Cloud Shell you're already signed in).
#   3. Run: bash install.sh
#
# It asks for your setup key and registry password when it runs, so they never sit in this file. To upgrade later,
# download the new kit, copy your values into its install.sh and run it again: press Enter at both questions to keep
# what the site already has.

# ---- Your values --------------------------------------------------------------------------------------------------

# A name for the Azure resource group the site goes in. Created if it doesn't exist.
RESOURCE_GROUP=mgxrm

# The Azure region, e.g. uksouth, westeurope, eastus.
LOCATION=uksouth

# The file listing your Dataverse environments (step 1 of the guide).
ENVIRONMENTS=environments.json

# Your registry username, from your licence in MGCRM's customer app. Not secret.
REGISTRY_USERNAME=

# Optional: the Object ID of the Entra security group whose members may use the site
# (Entra admin center > Groups > your group > Object ID). Needs Microsoft Entra ID P1 or P2.
# Leave it empty to let anyone in your tenant sign in. Emptying it later doesn't open up a site that was restricted:
# see "Who can use the site" in the guide.
ALLOWED_GROUP=

# Optional: the site's size. CPU from 0.25 to 2 in steps of 0.25; memory is twice the CPU in Gi (1 and 2Gi, 2 and 4Gi).
# Memory matters most: pages are cached in memory. Leave both empty for 0.5 vCPU and 1Gi on a first install, or to keep
# the size the site has now on an upgrade, including one set in the Azure portal. Set one and the other follows.
CPU=
MEMORY=

# Optional: yes keeps the site awake, so the first visit after a quiet spell doesn't wait while it starts (it costs a
# little more); no lets it sleep. Leave empty for no on a first install, or to keep what the site has now.
ALWAYS_ON=

# ---- Nothing to change below this line ----------------------------------------------------------------------------

set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "$here"
image=$(tr -d '[:space:]' <IMAGE)

# Reads one hidden answer. In a terminal, line editing is switched off while reading: macOS drops anything past 1,024
# characters in a line otherwise, and a setup key for many environments is longer than that.
ask_secret() {
  local prompt=$1 answer=
  if [[ -t 0 ]]; then
    local saved; saved=$(stty -g)
    trap 'stty "$saved"' EXIT
    trap 'stty "$saved"; exit 130' INT
    stty -echo -icanon min 1 time 0
    printf '%s' "$prompt" >&2   # only once nothing typed or pasted is shown
    IFS= read -r answer || true
    stty "$saved"; trap - EXIT INT
    echo >&2
  else
    IFS= read -r answer || true
  fi
  printf '%s' "${answer%$'\r'}"
}

echo "Visual Utils $image"
echo
setup_key=$(ask_secret "Paste your setup key, or press Enter to keep the site's current key (upgrade): ")
if [[ -z "${REGISTRY_PASSWORD:-}" ]]; then
  REGISTRY_PASSWORD=$(ask_secret "Paste your registry password, or press Enter to keep the site's current login (upgrade): ")
fi
if [[ -n "$REGISTRY_PASSWORD" ]]; then
  [[ -n "$REGISTRY_USERNAME" ]] || { echo "Fill in REGISTRY_USERNAME at the top of install.sh (from your licence)." >&2; exit 1; }
  export REGISTRY_SERVER=${image%%/*} REGISTRY_USERNAME REGISTRY_PASSWORD
else
  unset REGISTRY_SERVER REGISTRY_USERNAME REGISTRY_PASSWORD
fi
echo

args=(--resource-group "$RESOURCE_GROUP" --location "$LOCATION" --environments "$ENVIRONMENTS" --image "$image")
[[ -z "$setup_key" ]] || args+=(--setup-key "$setup_key")
[[ -z "$ALLOWED_GROUP" ]] || args+=(--allowed-group "$ALLOWED_GROUP")
[[ -z "$CPU" ]] || args+=(--cpu "$CPU")
[[ -z "$MEMORY" ]] || args+=(--memory "$MEMORY")
case "$ALWAYS_ON" in
  "") ;;
  yes) args+=(--always-on) ;;
  no) args+=(--can-sleep) ;;
  *) echo "ALWAYS_ON must be yes, no or empty." >&2; exit 1 ;;
esac
bash "$here/setup.sh" "${args[@]}"
