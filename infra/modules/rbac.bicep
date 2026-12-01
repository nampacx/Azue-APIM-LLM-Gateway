// The gateway's own Foundry User role lives in ai-gateway.bicep (the provider depends on it). The demo operator gets the data-plane roles the notebooks need.
param foundryAccountName string
param workspaceName string

@description('Object id of the demo operator; empty = no operator role assignments.')
param deployerPrincipalId string
param deployerPrincipalType string

// Foundry User (was Azure AI User): data plane for models, agents and projects
var foundryUserRoleId = '53ca6127-db72-4b80-b1b0-d745d6d5456d'
// Log Analytics Reader (kql() in the notebooks)
var logAnalyticsReaderRoleId = '73c42c96-874c-492b-b04d-ab87d138a893'

resource account 'Microsoft.CognitiveServices/accounts@2025-06-01' existing = {
  name: foundryAccountName
}

resource workspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' existing = {
  name: workspaceName
}

resource deployerAiUser 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (!empty(deployerPrincipalId)) {
  name: guid(account.id, deployerPrincipalId, foundryUserRoleId)
  scope: account
  properties: {
    principalId: deployerPrincipalId
    principalType: deployerPrincipalType
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', foundryUserRoleId)
  }
}

resource deployerLogReader 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (!empty(deployerPrincipalId)) {
  name: guid(workspace.id, deployerPrincipalId, logAnalyticsReaderRoleId)
  scope: workspace
  properties: {
    principalId: deployerPrincipalId
    principalType: deployerPrincipalType
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', logAnalyticsReaderRoleId)
  }
}
