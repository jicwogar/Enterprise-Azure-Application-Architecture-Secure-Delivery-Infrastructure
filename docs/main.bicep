
@description('Azure region for all resources')
param location string = 'eastus'

@description('Naming prefix for resources')
param prefix string = 'architect-prod'

@description('Local Windows administrator username')
param adminUsername string = 'azureadmin'

@secure()
@description('Windows administrator password supplied securely at deployment time')
param adminPassword string

@description('Validate SKU availability and quota before deployment')
param vmSize string = 'Standard_F1ads_v5'

// -----------------------------------------------------
// RESOURCE NAMING
// -----------------------------------------------------

var vnetName = 'vnet-${prefix}'
var nsgName = 'nsg-app-prod'
var publicIpName = 'pip-appgw-prod'
var appGatewayName = 'appgw-${prefix}'
var nicName = 'vm-app-prod-01389'
var vmName = 'vm-app-prod-01'

var appGatewaySubnetId = resourceId(
  'Microsoft.Network/virtualNetworks/subnets',
  vnetName,
  'appgw-subnet'
)

var appSubnetId = resourceId(
  'Microsoft.Network/virtualNetworks/subnets',
  vnetName,
  'app-subnet'
)

// -----------------------------------------------------
// NETWORK SECURITY GROUP
// -----------------------------------------------------

resource nsg 'Microsoft.Network/networkSecurityGroups@2023-05-01' = {
  name: nsgName
  location: location
  properties: {
    securityRules: [
      {
        name: 'Allow-AppGW-to-IIS-8080'
        properties: {
          description: 'Allow application gateway subnet to reach IIS backend'
          priority: 300
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourcePortRange: '*'
          destinationPortRange: '8080'
          sourceAddressPrefix: '10.10.0.0/24'
          destinationAddressPrefix: '10.10.1.4'
        }
      }
      {
        name: 'Allow-Bastion-RDP'
        properties: {
          description: 'Reserve private RDP access for future Azure Bastion'
          priority: 350
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourcePortRange: '*'
          destinationPortRange: '3389'
          sourceAddressPrefix: '10.10.4.0/26'
          destinationAddressPrefix: '10.10.1.4'
        }
      }
      {
        name: 'Deny-Other-VNet-Inbound'
        properties: {
          description: 'Deny other virtual network inbound traffic'
          priority: 400
          direction: 'Inbound'
          access: 'Deny'
          protocol: '*'
          sourcePortRange: '*'
          destinationPortRange: '*'
          sourceAddressPrefix: 'VirtualNetwork'
          destinationAddressPrefix: '*'
        }
      }
    ]
  }
}

// -----------------------------------------------------
// VIRTUAL NETWORK
// -----------------------------------------------------

resource vnet 'Microsoft.Network/virtualNetworks@2023-05-01' = {
  name: vnetName
  location: location
  properties: {
    addressSpace: {
      addressPrefixes: [
        '10.10.0.0/16'
      ]
    }
    subnets: [
      {
        name: 'appgw-subnet'
        properties: {
          addressPrefix: '10.10.0.0/24'
        }
      }
      {
        name: 'app-subnet'
        properties: {
          addressPrefix: '10.10.1.0/24'
          networkSecurityGroup: {
            id: nsg.id
          }
        }
      }
    ]
  }
}

// -----------------------------------------------------
// PUBLIC IP
// -----------------------------------------------------

resource publicIp 'Microsoft.Network/publicIPAddresses@2023-05-01' = {
  name: publicIpName
  location: location
  sku: {
    name: 'Standard'
  }
  zones: [
    '1'
    '2'
    '3'
  ]
  properties: {
    publicIPAllocationMethod: 'Static'
  }
}

// -----------------------------------------------------
// APPLICATION GATEWAY
// -----------------------------------------------------

resource appGateway 'Microsoft.Network/applicationGateways@2023-05-01' = {
  name: appGatewayName
  location: location
  zones: [
    '1'
    '2'
    '3'
  ]
  properties: {
    sku: {
      name: 'Standard_v2'
      tier: 'Standard_v2'
      capacity: 2
    }

    gatewayIPConfigurations: [
      {
        name: 'appGatewayIpConfig'
        properties: {
          subnet: {
            id: appGatewaySubnetId
          }
        }
      }
    ]

    frontendIPConfigurations: [
      {
        name: 'appGwPublicFrontendIp'
        properties: {
          publicIPAddress: {
            id: publicIp.id
          }
        }
      }
    ]

    frontendPorts: [
      {
        name: 'port_80'
        properties: {
          port: 80
        }
      }
    ]

    backendAddressPools: [
      {
        name: 'pool-iis-8080'
        properties: {
          backendAddresses: [
            {
              ipAddress: '10.10.1.4'
            }
          ]
        }
      }
    ]

    probes: [
      {
        name: 'custom-health-probe-8080'
        properties: {
          protocol: 'Http'
          host: '10.10.1.4'
          path: '/'
          interval: 30
          timeout: 30
          unhealthyThreshold: 3
          pickHostNameFromBackendHttpSettings: false
          match: {
            statusCodes: [
              '200-399'
            ]
          }
        }
      }
    ]

    backendHttpSettingsCollection: [
      {
        name: 'http-setting-8080'
        properties: {
          port: 8080
          protocol: 'Http'
          cookieBasedAffinity: 'Disabled'
          requestTimeout: 30
          probe: {
            id: resourceId(
              'Microsoft.Network/applicationGateways/probes',
              appGatewayName,
              'custom-health-probe-8080'
            )
          }
        }
      }
    ]

    httpListeners: [
      {
        name: 'http-listener'
        properties: {
          frontendIPConfiguration: {
            id: resourceId(
              'Microsoft.Network/applicationGateways/frontendIPConfigurations',
              appGatewayName,
              'appGwPublicFrontendIp'
            )
          }
          frontendPort: {
            id: resourceId(
              'Microsoft.Network/applicationGateways/frontendPorts',
              appGatewayName,
              'port_80'
            )
          }
          protocol: 'Http'
        }
      }
    ]

    requestRoutingRules: [
      {
        name: 'rule-http-to-backend'
        properties: {
          ruleType: 'Basic'
          priority: 100
          httpListener: {
            id: resourceId(
              'Microsoft.Network/applicationGateways/httpListeners',
              appGatewayName,
              'http-listener'
            )
          }
          backendAddressPool: {
            id: resourceId(
              'Microsoft.Network/applicationGateways/backendAddressPools',
              appGatewayName,
              'pool-iis-8080'
            )
          }
          backendHttpSettings: {
            id: resourceId(
              'Microsoft.Network/applicationGateways/backendHttpSettingsCollection',
              appGatewayName,
              'http-setting-8080'
            )
          }
        }
      }
    ]
  }
}

// -----------------------------------------------------
// NETWORK INTERFACE
// -----------------------------------------------------

resource nic 'Microsoft.Network/networkInterfaces@2023-05-01' = {
  name: nicName
  location: location
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          privateIPAllocationMethod: 'Static'
          privateIPAddress: '10.10.1.4'
          subnet: {
            id: appSubnetId
          }
        }
      }
    ]
  }
}

// -----------------------------------------------------
// WINDOWS SERVER VIRTUAL MACHINE
// -----------------------------------------------------

resource vm 'Microsoft.Compute/virtualMachines@2023-07-01' = {
  name: vmName
  location: location
  zones: [
    '1'
  ]
  properties: {
    hardwareProfile: {
      vmSize: vmSize
    }

    osProfile: {
      computerName: vmName
      adminUsername: adminUsername
      adminPassword: adminPassword
    }

    storageProfile: {
      imageReference: {
        publisher: 'MicrosoftWindowsServer'
        offer: 'WindowsServer'
        sku: '2022-datacenter-azure-edition'
        version: 'latest'
      }
      osDisk: {
        createOption: 'FromImage'
        managedDisk: {
          storageAccountType: 'Standard_LRS'
        }
      }
    }

    networkProfile: {
      networkInterfaces: [
        {
          id: nic.id
        }
      ]
    }
  }
}

// -----------------------------------------------------
// OUTPUTS
// -----------------------------------------------------

output virtualNetworkName string = vnet.name

output applicationGatewayName string = appGateway.name

output backendPrivateIp string = '10.10.1.4'

output publicIpAddress string = publicIp.properties.ipAddress

output virtualMachineName string = vm.name
