// Bifrost's outbound lane: a VNet subnet for the AI Gateway's backend connectivity (`properties.backend.subnet`).
// The gateway itself stays public; the subnet only gives its outbound calls a network identity, so the
// MCP Function can accept traffic from this subnet (service endpoint) and deny everything else.
param location string
param vnetName string
param nsgName string
param tags object

param addressPrefix string = '10.42.0.0/16'
param gatewaySubnetPrefix string = '10.42.1.0/24' // size not verified for AI Gateway; /24 is a safe superset

resource nsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: nsgName
  location: location
  tags: tags
  properties: {
    securityRules: [
      {
        name: 'allow-keyvault-outbound' // kept from the APIM setup; harmless, remove if your gateway does not need it
        properties: {
          priority: 100
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: 'VirtualNetwork'
          sourcePortRange: '*'
          destinationAddressPrefix: 'AzureKeyVault'
          destinationPortRange: '443'
        }
      }
    ]
  }
}

resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: vnetName
  location: location
  tags: tags
  properties: {
    addressSpace: { addressPrefixes: [addressPrefix] }
    subnets: [
      {
        name: 'snet-gateway-outbound'
        properties: {
          addressPrefix: gatewaySubnetPrefix
          networkSecurityGroup: { id: nsg.id }
          delegations: [
            { name: 'ai-gateway-backend', properties: { serviceName: 'Microsoft.App/environments' } } // required by aigateways.properties.backend.subnet
          ]
          // Calls to *.azurewebsites.net leave via the service endpoint, so the Function sees this subnet.
          serviceEndpoints: [{ service: 'Microsoft.Web' }]
        }
      }
    ]
  }
}

output gatewaySubnetId string = vnet.properties.subnets[0].id
