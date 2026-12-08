# Installing the site in Azure

The site runs as an Azure Container App in your own subscription. It reads Dataverse with a managed identity, so there are no secrets to store or rotate, and people sign in with their Entra ID accounts.

## What gets created

In the resource group you choose:

- **Container app** `mgxrm`, one replica of 0.5 vCPU and 1 GiB, which can sleep when unused (see [Size](#size)).
- **Container Apps environment** `mgxrm-env`, with a **Log Analytics workspace** `mgxrm-logs` for its logs (30 days).
- **Managed identity** `mgxrm-identity`.

In Entra ID:

- **mgxrm Dataverse reader**: the app registration the managed identity signs in to Dataverse as. It has a federated credential trusting the managed identity, and no secret.
- **mgxrm sign-in**: the app registration people sign in to the site with. ID tokens only, no secret. Who may sign in
  is set on its enterprise application in Entra (see [Who can use the site](#who-can-use-the-site)).

## Before you start

You need:

- **A bash terminal with the Azure CLI**, to run the kit's install script, `install.sh`:
  - **Mac:** the Terminal app, with the [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli)
    installed.
  - **Linux:** any shell with bash, with the Azure CLI installed.
  - **Windows:** Azure Cloud Shell, a bash terminal in the Azure portal that already has the Azure CLI. `install.sh`
    doesn't run in PowerShell or the Command Prompt.
- **Rights** to create a resource group in the Azure subscription, and to create Entra app registrations.
- **From your licence** in MGCRM's customer app: your **setup key** (open your licence and choose **Get my setup
  key**), and your **registry username and password**, which let Azure download the site (**Get my registry
  username** and **Get my registry password**). They work while your licence is active.
- **Optionally, an Entra security group** of the people allowed to use the site. Without one, anyone in your tenant
  can sign in. Giving a group access needs **Microsoft Entra ID P1 or P2** in your tenant (included in Microsoft 365
  E3 and E5, for example), and rights to assign groups to an application, such as the **Application Administrator**
  role. Only the group's direct members get in: groups inside it don't count.
- **One outbound address.** The site renews its licence key every day from `https://licence.mgcrm-labs.com`
  (HTTPS, port 443, outbound only). Container apps can reach the internet by default; if your network restricts
  outbound traffic, allow this address. Without it the site stops when its key ends, within 7 days.

## Install

1. **Get the kit.**
   - **Mac or Linux:** download [visual-utils-install-1.2.11.zip](https://github.com/mgcrmltd/visual-utils-install/releases/download/v1.2.11/visual-utils-install-1.2.11.zip) and unzip it.
   - **Windows:** sign in to [portal.azure.com](https://portal.azure.com), open **Cloud Shell** (the `>_` button at
     the top) and choose **Bash**. Then download and unzip the kit there:
     ```
     curl -fsSLO https://github.com/mgcrmltd/visual-utils-install/releases/download/v1.2.11/visual-utils-install-1.2.11.zip
     unzip -q visual-utils-install-1.2.11.zip -d visual-utils-install-1.2.11
     ```
2. **Sign in to Azure** in your terminal, as someone with the rights above:
   - **Mac or Linux:** `az login`.
   - **Cloud Shell:** you're already signed in.

   If you have more than one subscription, choose the one to install into:
   `az account set --subscription "<subscription name or id>"`.
3. **List your Dataverse environments.** In the kit's folder, copy `environments.example.json` to `environments.json`,
   and list each environment: a short `key` for the site's address bar, a `name`, and the environment `url`.
4. **Fill in your values** at the top of `install.sh`, in the kit's folder:

   | Value | What it is |
   |---|---|
   | `RESOURCE_GROUP` | A name for the Azure resource group the site goes in, e.g. `mgxrm`. Created if it doesn't exist |
   | `LOCATION` | The Azure region, e.g. `uksouth` |
   | `ENVIRONMENTS` | The file from step 3: `environments.json` |
   | `REGISTRY_USERNAME` | Your registry username, from your licence (**Get my registry username**), e.g. `lic-01006-k7q2xz` |
   | `ALLOWED_GROUP` | Optional: the Object ID of the group allowed in (Entra admin center > Groups > your group > Object ID). Leave it empty to let anyone in your tenant sign in |

   The site's image is already named in the kit, so there's nothing to fill in for it.
5. **Run `install.sh`.** In your terminal, go to the kit's folder and run it. On a Mac, if you unzipped it in
   Downloads:
   ```
   cd ~/Downloads/visual-utils-install-1.2.11
   bash install.sh
   ```
   In Cloud Shell:
   ```
   cd visual-utils-install-1.2.11
   bash install.sh
   ```
   It asks for your setup key and registry password: paste each one and press Enter. They aren't shown as you paste,
   and aren't saved anywhere. It then prints each step, the site's address, and the client ID you need in step 7.
6. **Create the read-only role.** In each Dataverse environment, create the security role **MGXRM Viewer** (see
   [The read-only role](#the-read-only-role) below). Nothing is installed in your environment.
7. **Add the site's application user.** In each environment, add **mgxrm Dataverse reader** as an application user,
   in the root business unit, with the **MGXRM Viewer** role. `install.sh` printed the exact steps and the client ID.
8. **Check it.** Open the site and check **Read check** for each environment.

## Upgrading and changing settings

To upgrade, get the new kit (step 1), copy your `environments.json` into its folder, fill in the same values at the
top of its `install.sh`, and run it (step 5). Press Enter at both questions: the site keeps its licence key and
registry login. The new version of the site comes with the kit. Then open **Read check**: if the new version reads
something the role doesn't allow yet, it says so (see [The read-only role](#the-read-only-role)).

To change your environments, edit `environments.json` and run `install.sh` again the same way. Paste a registry
password only if MGCRM gives you new registry details; `install.sh` then replaces the site's login.

`install.sh` calls `setup.sh`, also in the kit, which you can call directly, for example from your own automation.
Its options are at the top of the file.

## The read-only role

The site reads Dataverse as the application user you add in step 7 of Install, so this role is everything it can do there. It
only reads: the tables its pages show, their definitions, and audit history. It can't create, change, delete, assign
or share anything.

**Prefer to import it?** The same role is published as a managed solution,
[MgxrmViewer_managed.zip](https://github.com/mgcrmltd/visual-utils-install/tree/main/optional), attached to every
release. It holds the role and nothing else, and uninstalling it removes the role. It's optional: the steps below
give you the same role without importing anything.

Power Platform admin center > Environments > (environment) > Settings > Users + permissions > Security roles >
**New role**. Name it **MGXRM Viewer**, in the root business unit. Then set **Read** to **Organization** for each of
these, and leave everything else at None:

| Area | Set Read to Organization on | Privileges (as Read check names them) |
|---|---|---|
| Users and teams | Business Unit, Security Role, Team, User | `prvReadBusinessUnit` `prvReadRole` `prvReadTeam` `prvReadUser` |
| Activities | Activity | `prvReadActivity` |
| Organization | Organization | `prvReadOrganization` |
| Tables and columns | Entity, Attribute, Entity Relationship, Entity Key, OptionSet | `prvReadEntity` `prvReadAttribute` `prvReadRelationship` `prvReadEntityKey` `prvReadOptionSet` |
| Apps and customizations | Model-driven App, Canvas App, Site Map, System Form, View, System Chart, Web Resource | `prvReadAppModule` `prvReadCanvasApp` `prvReadCustomization` `prvReadSystemForm` `prvReadQuery` `prvReadSavedQueryVisualizations` `prvReadWebResource` |
| Solutions | Solution, Publisher, Solution Component Summary, Solution Component Definition, Component Layer | `prvReadSolution` `prvReadPublisher` `prvReadmsdyn_solutioncomponentsummary` `prvReadSolutionComponentDefinition` `prvReadmsdyn_componentlayer` |
| Processes and plug-ins | Process, Plug-in Assembly, Plug-in Type, Sdk Message, Sdk Message Processing Step, Sdk Message Processing Step Image, Service Endpoint | `prvReadWorkflow` `prvReadPluginAssembly` `prvReadPluginType` `prvReadSdkMessage` `prvReadSdkMessageProcessingStep` `prvReadSdkMessageProcessingStepImage` `prvReadServiceEndpoint` |
| Configuration | Environment Variable Definition, Connection Reference | `prvReadEnvironmentVariableDefinition` `prvReadconnectionreference` |
| Custom APIs, for Role coverage | Custom API | `prvReadCustomAPI` |
| Other components, named on the Dependencies page | Connection Role, Duplicate Detection Rule, Email Template, Entity Map, Field Security Profile, Hierarchy Rule, Mobile Offline Profile, Report, SLA | `prvReadConnectionRole` `prvReadDuplicateRule` `prvReadEmailTemplate` `prvReadEntityMap` `prvReadFieldSecurityProfile` `prvReadHierarchyRule` `prvReadMobileOfflineProfile` `prvReadReport` `prvReadSLA` |
| Miscellaneous privileges | View Audit History, View Audit Summary, View Audit Partitions | `prvReadRecordAuditHistory` `prvReadAuditSummary` `prvReadAuditPartitions` |

Some rows share one privilege with other tables, so the editor may tick a few related rows for you (Site Map ticks the
other customization tables, Solution ticks Solution Component). That's expected. Dataverse puts four SharePoint
privileges on every new role by itself (Read, Create and Write on SharePoint Data, Read on SharePoint Document), and the
imported role gets them too. Read check lists them but doesn't count them, so you can leave them. If the role has anything
else set, set it to None. `privileges.txt` lists the same privileges.

**Read check** on the site checks the role both ways: it flags any Read that's missing or short of Organization, and
warns if the site's identity holds anything beyond this list, such as a Write privilege or the System Administrator
role.

Some of these tables only exist with certain Dynamics 365 apps (SLA, for example). If the editor has no row for one,
skip it: Read check shows it as not in this environment.

**The role changes from time to time**, when the site starts reading something new. After an upgrade, open **Read
check**: it lists any Read the role is missing. Then either import the kit's new `MgxrmViewer_managed.zip` over the old
one, or add the missing rows by hand. Role 1.0.3.0 (the first release after Visual Utils 1.2.6) adds Read on System Chart, Web Resource,
Solution Component Definition, Component Layer, Sdk Message Processing Step Image, Service Endpoint, Connection Role,
Duplicate Detection Rule, Email Template, Entity Map, Field Security Profile, Hierarchy Rule, Mobile Offline Profile,
Report and SLA. Without them the Dependencies page can't name some components or show where they came from. Role
1.0.4.0 adds Read on Custom API, for the Coverage page's check of each custom API's execute privilege; the page also
reads which field security profiles allow each secured column, which follows the Read on Field Security Profile the
role already has.

## Who can use the site

Entra decides, not the site. With `ALLOWED_GROUP` filled in, `install.sh` assigns that group to the enterprise application
**mgxrm sign-in** and switches on **Assignment required**, so Entra turns away anyone not assigned before they reach
the site. Without it, anyone in your tenant can sign in.

To change who has access later, use Entra admin center > Enterprise apps > **mgxrm sign-in**:

- **Users and groups**: add or remove groups, or individual people. Without Entra ID P1 or P2 you can only add people
  one by one: leave `ALLOWED_GROUP` empty, then add them here and set **Assignment required** to Yes
  under **Properties**.
- **Properties > Assignment required**: No lets anyone in your tenant sign in again.

Running `install.sh` again with `ALLOWED_GROUP` empty leaves all of this as it is, so it never opens the site up by
itself. A site installed before version 1.2.2 kept its group in its own settings: running `install.sh` again moves
that group to Entra. Running it with a different group adds that group; it doesn't remove the old one, so remove
it under **Users and groups** (`install.sh` tells you when others are assigned). People turned away see Entra's own
message, and the attempt is in your Entra sign-in logs.

## Licence

The site reads only the Dataverse environments your licence names, by address or organization id, and only in the tenant it was issued for. You choose those environments in MGCRM's customer app.

You never handle licence keys after setup. The setup key starts the site off; from then on it renews its own key every day from `licence.mgcrm-labs.com`, and each key lasts 7 days. Changes you make in the customer app (adding or removing an environment) and renewals of your subscription reach the site within a day. If the site can't renew, for example because outbound traffic to that address is blocked, a banner warns you in the last 3 days and the site stops when its key ends. There is no grace period. The **Licence** page shows what the key covers, when it ends, and when it last renewed.

## Size

The site is one container. A first install gives it 0.5 vCPU and 1 GiB of memory, and lets it sleep when nobody is
using it, so the first visit after a quiet spell waits a few seconds while it starts. To change that, set `CPU`,
`MEMORY` and `ALWAYS_ON` in `install.sh` and run it again (or pass `--cpu`, `--memory` and `--always-on` or
`--can-sleep` to `setup.sh`).

The Container Apps environment the kit creates is consumption only, which allows these sizes, CPU and memory together:

| vCPU | Memory |
| --- | --- |
| 0.25 | 0.5Gi |
| 0.5 | 1Gi (the default) |
| 0.75 | 1.5Gi |
| 1 | 2Gi |
| 1.25 | 2.5Gi |
| 1.5 | 3Gi |
| 1.75 | 3.5Gi |
| 2 | 4Gi (the most) |

Memory is always twice the CPU, so set one and the other follows. Any other pair is refused before anything is
deployed. Going past 2 vCPU and 4 GiB needs a workload profiles environment, which the kit doesn't create.
([Azure's sizes](https://learn.microsoft.com/azure/container-apps/containers#allocations).)

**Memory matters most.** Each environment and set of chosen solutions keeps its pages in memory for 15 minutes, so
more people looking at more solutions need more of it. More CPU helps little: reads from one Dataverse environment
run one at a time and mostly wait for Dataverse.

**Upgrades keep the size.** Running `install.sh` again with `CPU`, `MEMORY` and `ALWAYS_ON` empty keeps what the site
has now, including a size set in the Azure portal or with `az containerapp update`.

## Limits

- **One replica.** Reads are cached in memory and sign-in cookies use in-memory keys, so more replicas would not share them. A restart signs people out. A bigger site means one bigger container: see [Size](#size), up to 2 vCPU and 4 GiB.
