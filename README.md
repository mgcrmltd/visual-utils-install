# Installing the site in Azure

The site runs as an Azure Container App in your own subscription. It reads Dataverse with a managed identity, so there are no secrets to store or rotate, and people sign in with their Entra ID accounts.

## What gets created

In the resource group you choose:

- **Container app** `mgxrm`, one replica, which can sleep when unused.
- **Container Apps environment** `mgxrm-env`, with a **Log Analytics workspace** `mgxrm-logs` for its logs (30 days).
- **Managed identity** `mgxrm-identity`.

In Entra ID:

- **mgxrm Dataverse reader**: the app registration the managed identity signs in to Dataverse as. It has a federated credential trusting the managed identity, and no secret.
- **mgxrm sign-in**: the app registration people sign in to the site with. ID tokens only, no secret.

## Before you start

- The Azure CLI, signed in with `az login` to the tenant and subscription to install into.
- Rights to create a resource group and Entra app registrations.
- Optionally, an Entra security group of the people allowed to use the site. Without one, anyone in the tenant can sign in.
- **One outbound address.** The site renews its licence key every day from `https://licence.mgcrm-labs.com`
  (HTTPS, port 443, outbound only). Container apps can reach the internet by default; if your network restricts
  outbound traffic, allow this address. Without it the site stops when its key ends, within 7 days.

## Install

1. Copy `environments.example.json` and list your Dataverse environments: a short `key` for the address bar, a `name`, and the environment `url`.
2. Run:

   ```
   ./setup.sh --resource-group mgxrm --location uksouth \
              --image <image> --setup-key <key> \
              --environments environments.json \
              --allowed-group <group object id>
   ```

   `<image>` and the three registry settings come with your licence: set `REGISTRY_SERVER`, `REGISTRY_USERNAME` and `REGISTRY_PASSWORD` before running the script. The setup key is in MGCRM's customer app: open your licence and choose **Get my setup key**.
3. In each Dataverse environment, create the read-only security role **MGXRM Viewer** (see [The read-only role](#the-read-only-role) below). Nothing is installed in your environment.
4. Still in each environment, add **mgxrm Dataverse reader** as an application user, in the root business unit, with the **MGXRM Viewer** role. The script prints the exact steps and the client ID.
5. Open the site and check **Read check** for each environment.

To change the environments or move to a new image, edit the file or the `--image` value and run the script again. It reuses everything that already exists.

## The read-only role

The site reads Dataverse as the application user you add in step 4, so this role is everything it can do there. It
only reads: the tables its pages show, their definitions, and audit history. It can't create, change, delete, assign
or share anything.

Power Platform admin center > Environments > (environment) > Settings > Users + permissions > Security roles >
**New role**. Name it **MGXRM Viewer**, in the root business unit. Then set **Read** to **Organization** for each of
these, and leave everything else at None:

| Area | Set Read to Organization on |
|---|---|
| Users and teams | Business Unit, Security Role, Team, User |
| Activities | Activity |
| Organization | Organization |
| Tables and columns | Entity, Attribute, Entity Relationship, Entity Key, OptionSet |
| Apps and customizations | Model-driven App, Canvas App, Site Map, System Form, View |
| Solutions | Solution, Publisher, Solution Component Summary |
| Processes and plug-ins | Process, Plug-in Assembly, Plug-in Type, Sdk Message, Sdk Message Processing Step |
| Configuration | Environment Variable Definition, Connection Reference |
| Miscellaneous privileges | View Audit History, View Audit Summary, View Audit Partitions |

Some rows share one privilege with other tables, so the editor may tick a few related rows for you (Site Map ticks the
other customization tables, Solution ticks Solution Component). That's expected. If the new role already has
anything else set, for example on the SharePoint tables, set it to None. `privileges.txt` lists the same privileges
by their Dataverse names, and **Read check** on the site tells you if any Read is missing or short of Organization.

**Prefer to import it?** The same role is published as a managed solution,
[MgxrmViewer_managed.zip](https://github.com/mgcrmltd/visual-utils-install/tree/main/optional), attached to every
release. It holds the role and nothing else, and uninstalling it removes the role. It's optional: the steps above
give you the same role without importing anything.

## Licence

The site reads only the Dataverse environments your licence names, by address or organization id, and only in the tenant it was issued for. You choose those environments in MGCRM's customer app.

You never handle licence keys after setup. The setup key starts the site off; from then on it renews its own key every day from `licence.mgcrm-labs.com`, and each key lasts 7 days. Changes you make in the customer app (adding or removing an environment) and renewals of your subscription reach the site within a day. If the site can't renew, for example because outbound traffic to that address is blocked, a banner warns you in the last 3 days and the site stops when its key ends. There is no grace period. The **Licence** page shows what the key covers, when it ends, and when it last renewed.

## Limits

- **One replica.** Reads are cached in memory and sign-in cookies use in-memory keys, so more replicas would not share them. A restart signs people out.
- **Group restriction and very large group counts.** The group check uses the `groups` claim in the sign-in token. Entra leaves that claim out for people in more than 200 groups, and the site then turns them away.
