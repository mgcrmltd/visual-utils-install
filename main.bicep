// mgxrm site in the customer's own subscription: a container app with a user-assigned managed identity.
// Deployed twice by setup.sh: first without the app (deployApp = false) to get the identity and the site's address,
// which the Entra app registrations need; then with the app, once those registrations exist.

@description('Short name used for every resource. Also the first part of the site address.')
@minLength(3)
@maxLength(24)
param name string = 'mgxrm'

param location string = resourceGroup().location

@description('False on the first pass: creates the identity and the Container Apps environment only.')
param deployApp bool = true

@description('Container image, for example ghcr.io/mgcrmltd/mgxrm-site:1.0.0.')
param image string = ''

@description('Registry login, only when the image is in a private registry.')
param registryServer string = ''
param registryUsername string = ''
@secure()
param registryPassword string = ''

@description('Client id of the app registration the managed identity signs in as to Dataverse.')
param dataverseAppClientId string = ''

@description('Client id of the app registration people sign in to the site with.')
param signInClientId string = ''

@description('Object id of the Entra group whose members may use the site. Empty lets anyone in the tenant sign in.')
param allowedGroupId string = ''

@description('Licence key from the publisher. The site only reads Dataverse with a valid key for this tenant.')
param licenceKey string = ''

@description('Dataverse environments to show: [{ key, name, url }].')
param environments array = []

@description('0 lets the site sleep when unused, so the first visit after a quiet spell takes a few seconds longer. 1 keeps it awake.')
@minValue(0)
@maxValue(1)
param minReplicas int = 0

param cpu string = '0.5'
param memory string = '1Gi'

var tenantId = tenant().tenantId
var privateRegistry = !empty(registryServer)

resource logs 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: '${name}-logs'
  location: location
  properties: {
    sku: { name: 'PerGB2018' }
    retentionInDays: 30
  }
}

resource identity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: '${name}-identity'
  location: location
}

resource appEnvironment 'Microsoft.App/managedEnvironments@2024-03-01' = {
  name: '${name}-env'
  location: location
  properties: {
    appLogsConfiguration: {
      destination: 'log-analytics'
      logAnalyticsConfiguration: {
        customerId: logs.properties.customerId
        sharedKey: logs.listKeys().primarySharedKey
      }
    }
  }
}

var environmentSettings = flatten(map(range(0, length(environments)), i => [
  { name: 'Environments__${i}__Key', value: environments[i].key }
  { name: 'Environments__${i}__Name', value: environments[i].name }
  { name: 'Environments__${i}__Url', value: environments[i].url }
]))

var settings = concat([
  { name: 'Identity__TenantId', value: tenantId }
  { name: 'Identity__AppClientId', value: dataverseAppClientId }
  { name: 'Identity__ManagedIdentityClientId', value: identity.properties.clientId }
  { name: 'Entra__TenantId', value: tenantId }
  { name: 'Entra__ClientId', value: signInClientId }
  { name: 'Entra__AllowedGroupId', value: allowedGroupId }
  { name: 'Licence__Key', value: licenceKey }
], environmentSettings)

resource app 'Microsoft.App/containerApps@2024-03-01' = if (deployApp) {
  name: name
  location: location
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: { '${identity.id}': {} }
  }
  properties: {
    managedEnvironmentId: appEnvironment.id
    configuration: {
      ingress: {
        external: true
        targetPort: 8080
        transport: 'auto'
        allowInsecure: false
      }
      secrets: privateRegistry ? [{ name: 'registry-password', value: registryPassword }] : []
      registries: privateRegistry ? [{ server: registryServer, username: registryUsername, passwordSecretRef: 'registry-password' }] : []
    }
    template: {
      containers: [
        {
          name: 'site'
          image: image
          resources: { cpu: json(cpu), memory: memory }
          env: settings
          probes: [
            { type: 'Liveness', httpGet: { path: '/healthz', port: 8080 }, periodSeconds: 30 }
            { type: 'Readiness', httpGet: { path: '/healthz', port: 8080 }, periodSeconds: 10 }
          ]
        }
      ]
      // One replica: reads are cached in memory and sign-in cookies are protected with in-memory keys.
      scale: { minReplicas: minReplicas, maxReplicas: 1 }
    }
  }
}

output siteUrl string = 'https://${name}.${appEnvironment.properties.defaultDomain}'
output managedIdentityClientId string = identity.properties.clientId
output managedIdentityPrincipalId string = identity.properties.principalId
output tenantId string = tenantId
