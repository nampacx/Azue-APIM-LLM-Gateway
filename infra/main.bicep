// HEIMDAL – Azure AI Gateway (Microsoft.ApiManagement/aigateways) as LLM + agent gateway (Bifrost).
// Scope: resource group in Sweden Central. Public endpoints; the gateway's backend subnet locks the MCP Function to the gateway.
targetScope = 'resourceGroup'

@description('Azure region. Sweden Central for model availability.')
param location string = 'swedencentral'

@description('Environment label (dev, test, prod). Tag only; the resource group name carries it.')
param environment string = 'dev'

@description('Project prefix used in resource names (vowels dropped to keep names short).')
param prefix string = 'hmdl'

@description('Short unique suffix to keep global names unique (storage, AI Gateway, Foundry subdomain).')
@minLength(3)
@maxLength(8)
param suffix string = take(uniqueString(resourceGroup().id), 6)

@description('AI Gateway SKU name (the CLI quickstart returns "Premium").')
param gatewaySku string = 'Premium'

@description('Deploy MAI-Thinking-1 (preview) in Foundry. It is not registered in the AI Gateway. Needs GlobalStandard quota, which defaults to 0 – request it first, then set true.')
param enableMai bool = false

@description('Add the local Ollama model provider (asgard-ollama) reached through an ngrok tunnel. Prepared by scripts/ollama_tunnel.py.')
param enableOllama bool = false

@description('Public ngrok URL of the local Ollama (no trailing slash). Empty = backend not created.')
param ollamaUrl string = ''

@description('Comma-separated Ollama model names; registered as models/aliases on the local provider (colons and underscores become dashes in the alias name).')
param ollamaModels string = ''

@secure()
@description('ngrok basic-auth credentials "user:password" protecting the tunnel; the gateway sends them to the provider.')
param ollamaAuth string = ''

@description('Foundry project name.')
param foundryProjectName string = 'proj-${prefix}-vngrs'

@secure()
@description('Function `mcp_extension` system key, sent by the gateway tool server as x-functions-key. Empty on the first deployment; the deploy script / azd hook passes the current key so a redeploy keeps MCP working.')
param mcpKey string = ''

@description('Object id of the person (or service principal) running the demo. Gets data-plane roles for the notebooks (Foundry agents, Log Analytics queries). Empty = skip.')
param deployerPrincipalId string = ''

@allowed(['User', 'ServicePrincipal', 'Group'])
param deployerPrincipalType string = 'User'

// Defaults below come from infra/config/heimdal.json, shared with scripts/deploy.py and notebooks/heimdal_helpers.py.

@description('Model deployments in Foundry. Each: { name, model, version, format, sku, capacity }. Default: infra/config/heimdal.json.')
param models array = loadJsonContent('config/heimdal.json', '$.models')

@description('Router tier -> deployment name. Backs the tier-pym / tier-stark / tier-thanos aliases and the heimdal-auto failover chain.')
param tierModels object = loadJsonContent('config/heimdal.json', '$.tierModels')

@description('Token limit per caller and minute.')
param tokenLimits object = loadJsonContent('config/heimdal.json', '$.tokenLimits')

@description('Daily dollar budget per caller; premium users get the premium amount.')
param costLimits object = loadJsonContent('config/heimdal.json', '$.costLimits')

@description('Demo users: one gateway runtime API key each.')
param demoUsers array = loadJsonContent('config/heimdal.json', '$.demoUsers')

var activeModels = enableMai ? models : filter(models, m => m.format != 'Microsoft')

// Only wire Ollama when the hook delivered a tunnel URL (a backend URL cannot be empty).
var ollamaOn = enableOllama && !empty(ollamaUrl) && !empty(ollamaModels)

var tags = {
  project: 'heimdal'
  environment: environment
  theme: 'mcu'
  purpose: 'ai-gateway-demo'
}

// Backend subnet of the AI Gateway; the MCP Function only accepts traffic from it.
module network 'modules/network.bicep' = {
  name: 'network'
  params: {
    location: location
    vnetName: 'vnet-${prefix}-bfrst-${suffix}'
    nsgName: 'nsg-${prefix}-bfrst-${suffix}'
    tags: tags
  }
}

module monitoring 'modules/monitoring.bicep' = {
  name: 'monitoring'
  params: {
    location: location
    logName: 'log-${prefix}-llsng-${suffix}'
    appInsightsName: 'appi-${prefix}-llsng-${suffix}'
    tags: tags
  }
}

module foundry 'modules/foundry.bicep' = {
  name: 'foundry'
  params: {
    location: location
    accountName: 'aif-${prefix}-sgrd-${suffix}'
    projectName: foundryProjectName
    models: activeModels
    workspaceId: monitoring.outputs.workspaceId
    tags: tags
  }
}

module rbac 'modules/rbac.bicep' = {
  name: 'rbac'
  params: {
    foundryAccountName: foundry.outputs.accountName
    gatewayPrincipalId: gateway.outputs.principalId
    workspaceName: monitoring.outputs.workspaceName
    deployerPrincipalId: deployerPrincipalId
    deployerPrincipalType: deployerPrincipalType
  }
}

module mcp 'modules/mcp-function.bicep' = {
  name: 'shield-mcp'
  params: {
    location: location
    functionAppName: 'func-${prefix}-shld-mcp-${suffix}'
    planName: 'asp-${prefix}-shld-${suffix}'
    storageName: take(toLower(replace('st${prefix}${suffix}', '-', '')), 24)
    appInsightsConnectionString: monitoring.outputs.appInsightsConnectionString
    allowedSubnetId: network.outputs.gatewaySubnetId
    tags: tags
  }
}

module gateway 'modules/ai-gateway.bicep' = {
  name: 'ai-gateway'
  params: {
    location: location
    gatewayName: 'aigw-${prefix}-${suffix}'
    gatewaySku: gatewaySku
    subnetId: network.outputs.gatewaySubnetId
    appInsightsName: monitoring.outputs.appInsightsName
    foundryAccountName: foundry.outputs.accountName
    foundryEndpoint: foundry.outputs.endpoint
    models: activeModels
    tierModels: tierModels
    tokenLimitPerMinute: tokenLimits.perMinute
    costLimits: costLimits
    demoUsers: demoUsers
    mcpBackendUrl: 'https://${mcp.outputs.defaultHostName}'
    mcpKey: mcpKey
    ollamaEnabled: ollamaOn
    ollamaUrl: ollamaUrl
    ollamaModels: ollamaOn ? ollamaModels : 'none'
    ollamaAuth: ollamaAuth
    tags: tags
  }
}

output resourceGroup string = resourceGroup().name
output gatewayName string = gateway.outputs.name
output gatewayHostname string = gateway.outputs.hostname
output foundryAccountName string = foundry.outputs.accountName
output foundryProjectName string = foundry.outputs.projectName
output foundryEndpoint string = foundry.outputs.endpoint
output functionAppName string = mcp.outputs.name
output appInsightsName string = monitoring.outputs.appInsightsName
output logAnalyticsWorkspaceId string = monitoring.outputs.workspaceCustomerId
output ollamaEnabled bool = ollamaOn
