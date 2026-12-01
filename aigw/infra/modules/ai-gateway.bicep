// Bifrost on the Azure AI Gateway service (Microsoft.ApiManagement/aigateways, GA):
// the gateway, its Foundry (+ optional Ollama) providers, registered models, aliases, per-user runtime keys,
// the S.H.I.E.L.D. MCP tool server and the Application Insights exporter.
// Property names follow the 2026-11-01 reference: https://learn.microsoft.com/azure/templates/microsoft.apimanagement/2026-11-01/aigateways
param location string
param gatewayName string
@description('Gateway SKU name. The CLI quickstart returns "Premium".')
param gatewaySku string = 'Premium'
@description('Subnet delegated to Microsoft.App/environments, used for backend calls (the MCP Function allows only it).')
param subnetId string
param appInsightsName string
param foundryAccountName string
param foundryEndpoint string
@description('Foundry deployments to register: { name, model, version, format, ... }. Only format "OpenAI" is registered.')
param models array
param tierModels object
@description('Tokens per minute per caller (API key), shared across all aliases of the workspace.')
param tokenLimitPerMinute int
@description('Daily budget in US dollars per caller. premium users get the premium amount (cost-limit override per API key).')
param costLimits object
@description('Demo users: { name, tier } with tier "standard" or "premium". One runtime API key each.')
param demoUsers array
@description('Function app base URL (https://<host>); the MCP extension lives under /runtime/webhooks/mcp.')
param mcpBackendUrl string
@secure()
@description('Function mcp_extension system key; sent to the Function as x-functions-key by the tool server.')
param mcpKey string
param ollamaEnabled bool = false
param ollamaUrl string = ''
@description('Comma-separated Ollama model names ("none" when disabled).')
param ollamaModels string = 'none'
@secure()
@description('ngrok basic-auth credentials "user:password".')
param ollamaAuth string = ''
param tags object

var ws = 'default'
var openAiHost = replace(foundryEndpoint, 'cognitiveservices.azure.com', 'openai.azure.com')
var foundryProvider = 'asgard-foundry'
var ollamaProvider = 'asgard-ollama'

resource gateway 'Microsoft.ApiManagement/aigateways@2026-11-01' = {
  name: gatewayName
  location: location
  tags: tags
  sku: { name: gatewaySku }
  identity: { type: 'SystemAssigned' }
  properties: {
    publicNetworkAccess: 'Enabled'
    backend: { subnet: { id: subnetId } }
  }
}

// The 'default' workspace is created by the service (read-only resource type).
resource workspace 'Microsoft.ApiManagement/aigateways/workspaces@2026-11-01' existing = {
  parent: gateway
  name: ws
}

resource appi 'Microsoft.Insights/components@2020-02-02' existing = {
  name: appInsightsName
}

resource foundryAccount 'Microsoft.CognitiveServices/accounts@2025-06-01' existing = {
  name: foundryAccountName
}

// ---- Telemetry ------------------------------------------------------------
resource exporter 'Microsoft.ApiManagement/aigateways/workspaces/telemetryExporters@2026-11-01' = {
  parent: workspace
  name: 'heimdal-appinsights'
  properties: {
    telemetryExporterType: 'ApplicationInsights'
    applicationInsights: {
      resourceId: appi.id
      connectionString: appi.properties.ConnectionString
    }
    payloadCapture: false // no prompts or completions in telemetry
  }
}

// ---- Providers ------------------------------------------------------------
// Foundry User (formerly Azure AI User) for the gateway identity. Created here so the provider and models depend on it.
var foundryUserRoleId = '53ca6127-db72-4b80-b1b0-d745d6d5456d'

resource gatewayFoundryUser 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(foundryAccount.id, gateway.id, foundryUserRoleId)
  scope: foundryAccount
  properties: {
    principalId: gateway.identity.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', foundryUserRoleId)
  }
}

resource foundry 'Microsoft.ApiManagement/aigateways/workspaces/modelProviders@2026-11-01' = {
  parent: workspace
  name: foundryProvider
  properties: {
    modelProviderType: 'Foundry'
    displayName: 'Asgard Foundry'
    foundry: {
      endpoint: { url: openAiHost }
      resourceIds: [foundryAccount.id]
    }
    authentication: { managedIdentity: {} } // system-assigned identity of the gateway
  }
  dependsOn: [gatewayFoundryUser]
}

// Local Ollama through an ngrok tunnel: OpenAI-compatible surface on /v1, ngrok basic auth injected as a secret header.
resource ollama 'Microsoft.ApiManagement/aigateways/workspaces/modelProviders@2026-11-01' = if (ollamaEnabled) {
  parent: workspace
  name: ollamaProvider
  properties: {
    modelProviderType: 'Custom'
    displayName: 'Local Ollama (ngrok)'
    custom: { endpoint: { url: '${ollamaUrl}/v1' } }
    authentication: {
      headers: [
        { name: 'Authorization', value: 'Basic ${base64(ollamaAuth)}' }
        { name: 'ngrok-skip-browser-warning', value: '1' }
      ]
    }
  }
}

// ---- Registered models (registration only, nothing is deployed) -----------------
var foundryModels = filter(models, m => m.format == 'OpenAI')

resource foundryModelRes 'Microsoft.ApiManagement/aigateways/workspaces/modelProviders/models@2026-11-01' = [for m in foundryModels: {
  parent: foundry
  name: m.name
  properties: {
    displayName: m.name
    deployment: {
      modelName: m.model
      modelVersion: m.version
      resourceId: '${foundryAccount.id}/deployments/${m.name}'
    }
    endpoints: contains(toLower(m.model), 'embedding')
      ? [{ api: 'v1/embeddings', path: '/openai/v1/embeddings' }]
      : [
          { api: 'v1/chat/completions', path: '/openai/v1/chat/completions' }
          { api: 'v1/responses', path: '/openai/v1/responses' }
        ]
  }
}]

// Ollama model names such as "llama3.2:3b" are not valid resource names: the alias/registration uses a sanitized name.
var ollamaNames = ollamaEnabled && ollamaModels != 'none' ? map(split(ollamaModels, ','), n => trim(n)) : []
var ollamaIds = map(ollamaNames, n => toLower(replace(replace(n, ':', '-'), '_', '-')))

resource ollamaModelRes 'Microsoft.ApiManagement/aigateways/workspaces/modelProviders/models@2026-11-01' = [for (n, i) in ollamaNames: {
  parent: ollama
  name: ollamaIds[i]
  properties: {
    displayName: n
    deployment: { modelName: n }
    endpoints: contains(toLower(n), 'embed')
      ? [{ api: 'v1/embeddings', path: '/embeddings' }]
      : [{ api: 'v1/chat/completions', path: '/chat/completions' }]
  }
}]

// ---- Runtime API keys: one per demo user (the key is the caller identity for limits and telemetry) ---------
resource apiKeys 'Microsoft.ApiManagement/aigateways/apiKeys@2026-11-01' = [for u in demoUsers: {
  parent: gateway
  name: u.name
  properties: {
    displayName: 'Heimdal demo user ${u.name}'
    state: 'active'
  }
}]

// ---- Aliases (the names clients put in "model") -----------------------------------
func modelId(gw string, provider string, name string) string =>
  resourceId('Microsoft.ApiManagement/aigateways/workspaces/modelProviders/models', gw, 'default', provider, name)

var premiumUsers = filter(demoUsers, u => u.tier == 'premium')

// Same guardrails on every alias, counted per caller across the whole workspace:
// a tokens-per-minute limit and a daily dollar budget (premium users get a bigger one through a per-key override).
var aliasPolicies = [
  {
    type: 'tokenLimit'
    scope: 'workspace'
    counterKey: ['identity']
    count: tokenLimitPerMinute
    period: 'minute'
  }
  {
    type: 'costLimit'
    id: 'daily-budget'
    scope: 'workspace'
    counterKey: ['identity']
    amount: costLimits.standardDaily
    period: 'day'
    overrides: map(premiumUsers, u => {
      apiKeyResourceId: resourceId('Microsoft.ApiManagement/aigateways/apiKeys', gatewayName, u.name)
      amount: costLimits.premiumDaily
    })
  }
]

var tierAliases = [
  { name: 'tier-pym', targets: [tierModels.pym], desc: 'Small/simple prompts (tier pym)' }
  { name: 'tier-stark', targets: [tierModels.stark], desc: 'Medium prompts (tier stark)' }
  { name: 'tier-thanos', targets: [tierModels.thanos], desc: 'Large/reasoning prompts (tier thanos)' }
  // Not content-based routing: lowest tier first, the next tiers only take over through the fallback policy below.
  { name: 'heimdal-auto', targets: [tierModels.pym, tierModels.stark, tierModels.thanos], desc: 'Default alias: cheapest tier first, failover to the larger tiers' }
]

resource tierAliasRes 'Microsoft.ApiManagement/aigateways/workspaces/aliases@2026-11-01' = [for a in tierAliases: {
  parent: workspace
  name: a.name
  properties: {
    aliasName: a.name
    description: a.desc
    backendModels: [for (t, i) in a.targets: {
      resourceId: modelId(gatewayName, foundryProvider, t)
      priority: i
    }]
    selectionOrder: ['priority']
    // Documented `fallback` policy (circuit breaker): after `threshold` consecutive failures of the first target,
    // requests go to the next targets for `tripDurationSeconds`. Exact semantics are unverified.
    policies: concat(aliasPolicies, length(a.targets) > 1 ? [
      {
        type: 'fallback'
        scope: 'resource'
        threshold: 3
        tripDurationSeconds: 60
        fallbackTargets: map(skip(a.targets, 1), t => { modelId: modelId(gatewayName, foundryProvider, t) })
      }
    ] : [])
  }
  dependsOn: [foundryModelRes, apiKeys]
}]

// One alias per registered Foundry deployment, same name as the deployment: clients can pick a model explicitly.
resource modelAliasRes 'Microsoft.ApiManagement/aigateways/workspaces/aliases@2026-11-01' = [for m in foundryModels: {
  parent: workspace
  name: m.name
  properties: {
    aliasName: m.name
    description: 'Foundry deployment ${m.name}'
    backendModels: [{ resourceId: modelId(gatewayName, foundryProvider, m.name) }]
    policies: aliasPolicies
  }
  dependsOn: [foundryModelRes, apiKeys]
}]

resource ollamaAliasRes 'Microsoft.ApiManagement/aigateways/workspaces/aliases@2026-11-01' = [for (n, i) in ollamaNames: {
  parent: workspace
  name: ollamaIds[i]
  properties: {
    aliasName: ollamaIds[i]
    description: 'Local Ollama model ${n}'
    backendModels: [{ resourceId: modelId(gatewayName, ollamaProvider, ollamaIds[i]) }]
    policies: aliasPolicies
  }
  dependsOn: [ollamaModelRes, apiKeys]
}]

// ---- MCP: S.H.I.E.L.D. tools served by the Azure Function ---------------------------------
// The MCP extension already speaks streamable HTTP; the gateway injects the Function key. The Function only accepts
// calls from the delegated subnet, so the key alone does not bypass the gateway.
resource mcpServer 'Microsoft.ApiManagement/aigateways/workspaces/toolServers@2026-11-01' = {
  parent: workspace
  name: 'shield-mcp'
  properties: {
    toolServerType: 'mcp'
    displayName: 'S.H.I.E.L.D. MCP'
    description: 'Avengers roster, missions and infinity stones as MCP tools (Azure Function).'
    path: 'shield-mcp'
    accessState: 'active'
    endpoints: [
      {
        id: 'shield-function'
        kind: 'mcp'
        mcp: {
          endpoint: { url: '${mcpBackendUrl}/runtime/webhooks/mcp' }
          transport: 'streamableHttp'
        }
        authentication: {
          headers: [
            { name: 'x-functions-key', value: empty(mcpKey) ? 'set-by-deploy-script' : mcpKey }
          ]
        }
      }
    ]
    // Placement of rate limits is unverified: the migration guide describes one baseline on the default workspace.
    policies: [
      {
        type: 'requestRateLimit'
        scope: 'resource'
        counterKey: ['identity']
        count: 30
        period: 'minute'
      }
    ]
  }
}

output name string = gateway.name
output principalId string = gateway.identity.principalId
output hostname string = gateway.properties.frontend.defaultHostname
output apiKeyNames array = [for (u, i) in demoUsers: apiKeys[i].name]
