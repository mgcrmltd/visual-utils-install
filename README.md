# Installing the site in Azure

The site runs as an Azure Container App in your own subscription. It reads Dataverse with a managed identity, so there are no secrets to store or rotate, and people sign in with their Entra ID accounts.

## What gets created

In the resource group you choose:

- **Container app** `mgxrm`, one replica, which can sleep when unused.
- **Container Apps environment** `mgxrm-env`, with a **Log Analytics workspace** `mgxrm-logs` for its logs (30 days).
- **Managed identity** `mgxrm-identity`.

In Entra ID:

- **mgxrm Dataverse reader**: the app registration the managed identity signs in to Dataverse as. It has a federated credential trusting the managed identity, and no secret.
- **mgxrm sign-in**: the app registration people sign in to the site with. ID tokens only, no secret. Who may sign in
  is set on its enterprise application in Entra (see [Who can use the site](#who-can-use-the-site)).

## Before you start

- The Azure CLI, signed in with `az login` to the tenant and subscription to install into.
- Rights to create a resource group and Entra app registrations.
- Optionally, an Entra security group of the people allowed to use the site. Without one, anyone in the tenant can
  sign in. Giving a group access needs **Microsoft Entra ID P1 or P2** in your tenant (included in Microsoft 365 E3
  and E5, for example), and rights to assign groups to an application, such as the **Application Administrator**
  role. Only the group's direct members get in: groups inside it don't count.
- **One outbound address.** The site renews its licence key every day from `https://licence.mgcrm-labs.com`
  (HTTPS, port 443, outbound only). Container apps can reach the internet by default; if your network restricts
  outbound traffic, allow this address. Without it the site stops when its key ends, within 7 days.

## Install

1. Copy `environments.example.json` to `environments.json` in the same folder, and list your Dataverse environments: a short `key` for the address bar, a `name`, and the environment `url`.
2. In a terminal, go to the folder you unzipped the kit into, set the three registry settings, and run the script.
   Every value is text you type or paste, not a path to a file, except `--environments`, which is the file from step 1.

   | Option | What it is | Where you get it |
   |---|---|---|
   | `--resource-group` | A name for the Azure resource group the site goes in. Created if it doesn't exist | You choose, e.g. `mgxrm` |
   | `--location` | The Azure region | You choose, e.g. `uksouth` |
   | `--image` | The name of the site's container image, with its version. Azure downloads it from MGCRM's registry; you don't download anything | The `IMAGE` file in this kit, e.g. `mgcrm.azurecr.io/mgxrm-site:1.2.2` |
   | `--setup-key` | Your licence's setup key: one long line of text with a dot in the middle. Paste it whole, in single quotes | MGCRM's customer app: open your licence and choose **Get my setup key** |
   | `--environments` | The file you wrote in step 1 | `environments.json` |
   | `--allowed-group` | Optional. The object id of the Entra security group whose members may use the site. The script gives the group access in Entra and turns everyone else away there. Leave it out to let anyone in your tenant sign in | Entra admin center > Groups > (group) > Object ID |
   | `REGISTRY_SERVER`, `REGISTRY_USERNAME`, `REGISTRY_PASSWORD` | The login Azure uses to download the image. Needed only the first time | MGCRM's customer app, on your licence |

   For example (the key and password are shortened here; yours are longer):

   ```
   cd ~/Downloads/visual-utils-install      # the folder you unzipped the kit into

   export REGISTRY_SERVER=mgcrm.azurecr.io
   export REGISTRY_USERNAME=contoso-ltd
   export REGISTRY_PASSWORD='Xq7…'

   ./setup.sh --resource-group mgxrm --location uksouth \
              --image mgcrm.azurecr.io/mgxrm-site:1.2.2 \
              --setup-key 'eyJ…kR4.MEU…x9w' \
              --environments environments.json \
              --allowed-group 3f2b8c1e-5d4a-4f6b-9c7e-2a1d0e9f8b7c
   ```

   The script prints each step, then the site's address and the two steps left for you below.
3. In each Dataverse environment, create the read-only security role **MGXRM Viewer** (see [The read-only role](#the-read-only-role) below). Nothing is installed in your environment.
4. Still in each environment, add **mgxrm Dataverse reader** as an application user, in the root business unit, with the **MGXRM Viewer** role. The script prints the exact steps and the client ID.
5. Open the site and check **Read check** for each environment.

To change the environments or move to a new image, edit the file or the `--image` value and run the script again. It reuses everything that already exists, including the site's registry login, so you don't need the registry settings again. Set all three only if MGCRM gives you new ones; the script then replaces the login.

## The read-only role

The site reads Dataverse as the application user you add in step 4, so this role is everything it can do there. It
only reads: the tables its pages show, their definitions, and audit history. It can't create, change, delete, assign
or share anything.

**Prefer to import it?** The same role is published as a managed solution,
[MgxrmViewer_managed.zip](https://github.com/mgcrmltd/visual-utils-install/tree/main/optional), attached to every
release. It holds the role and nothing else, and uninstalling it removes the role. It's optional: the steps below
give you the same role without importing anything.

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

## Who can use the site

Entra decides, not the site. With `--allowed-group`, the script assigns that group to the enterprise application
**mgxrm sign-in** and switches on **Assignment required**, so Entra turns away anyone not assigned before they reach
the site. Without it, anyone in your tenant can sign in.

To change who has access later, use Entra admin center > Enterprise apps > **mgxrm sign-in**:

- **Users and groups**: add or remove groups, or individual people. Without Entra ID P1 or P2 you can only add people
  one by one: run the script without `--allowed-group`, then add them here and set **Assignment required** to Yes
  under **Properties**.
- **Properties > Assignment required**: No lets anyone in your tenant sign in again.

Running the script again without `--allowed-group` leaves all of this as it is, so it never opens the site up by
itself. A site installed before version 1.2.2 kept its group in its own settings: running the script again moves
that group to Entra. Running it with a different group adds that group; it doesn't remove the old one, so remove
it under **Users and groups** (the script tells you when others are assigned). People turned away see Entra's own
message, and the attempt is in your Entra sign-in logs.

## Licence

The site reads only the Dataverse environments your licence names, by address or organization id, and only in the tenant it was issued for. You choose those environments in MGCRM's customer app.

You never handle licence keys after setup. The setup key starts the site off; from then on it renews its own key every day from `licence.mgcrm-labs.com`, and each key lasts 7 days. Changes you make in the customer app (adding or removing an environment) and renewals of your subscription reach the site within a day. If the site can't renew, for example because outbound traffic to that address is blocked, a banner warns you in the last 3 days and the site stops when its key ends. There is no grace period. The **Licence** page shows what the key covers, when it ends, and when it last renewed.

## Limits

- **One replica.** Reads are cached in memory and sign-in cookies use in-memory keys, so more replicas would not share them. A restart signs people out.
