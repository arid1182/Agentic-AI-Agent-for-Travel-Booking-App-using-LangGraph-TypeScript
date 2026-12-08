resource "azurerm_virtual_network" "main" {
    name                = "vnet-${var.name_prefix}-aks"
    address_space       = [var.address_space]
    location            = var.location
    resource_group_name = var.resource_group_name
    tags                = var.tags
}

resource "azurerm_subnet" "aks" {
    name                 = "snet-aks-nodes"
    resource_group_name  = var.resource_group_name
    virtual_network_name = azurerm_virtual_network.main.name
    address_prefixes     = [var.aks_subnet_cidr]

    # The subnet must wait for the default route (0.0.0.0/0) to exist on the
    # route table before it is created. AKS with outbound_type =
    # userDefinedRouting validates the route table at cluster creation time and
    # fails with ExistingRouteTableNotAssociatedWithSubnet or
    # RouteTableMissingDefaultRouteError if the association/route is missing.
    depends_on = [
        azurerm_route.default_via_firewall,
    ]
}

resource "azurerm_subnet" "api" {
    count                = var.enable_api_server_subnet ? 1 : 0
    name                 = "snet-api-aks"
    resource_group_name  = var.resource_group_name
    virtual_network_name = azurerm_virtual_network.main.name
    address_prefixes     = [var.api_subnet_cidr]

    delegation {
        name = "aks-apiserver"
        service_delegation {
        name    = "Microsoft.ContainerService/managedClusters"
        actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
        }
    }

}

# Dedicated subnet for Azure Firewall (name is mandatory)
resource "azurerm_subnet" "azure_firewall_subnet" {
    count                = var.enable_azure_firewall ? 1 : 0
    name                 = "AzureFirewallSubnet"
    resource_group_name  = var.resource_group_name
    virtual_network_name = azurerm_virtual_network.main.name
    address_prefixes     = [var.azure_firewall_subnet_cidr]
}

resource "azurerm_network_security_group" "aks" {
    name                = "nsg-${var.name_prefix}-aks"
    resource_group_name = var.resource_group_name
    location            = var.location
    tags                = var.tags
}

# VNet-internal traffic (kubelet, CNI overlay tunnel, NodePort range)
resource "azurerm_network_security_rule" "allow_vnet" {
    name                        = "AllowVnetInbound"
    priority                    = 100
    direction                   = "Inbound"
    access                      = "Allow"
    protocol                    = "*"
    source_port_range           = "*"
    destination_port_range      = "*"
    source_address_prefix       = "VirtualNetwork"
    destination_address_prefix  = "VirtualNetwork"
    resource_group_name         = var.resource_group_name
    network_security_group_name = azurerm_network_security_group.aks.name
}

# Azure Load Balancer health probes (required with UDR / standard LB)
resource "azurerm_network_security_rule" "allow_lb_probes" {
    name                        = "AllowAzureLoadBalancerProbes"
    priority                    = 110
    direction                   = "Inbound"
    access                      = "Allow"
    protocol                    = "Tcp"
    source_port_range           = "*"
    destination_port_range      = "65200-65535"
    source_address_prefix       = "AzureLoadBalancer"
    destination_address_prefix  = "VirtualNetwork"
    resource_group_name         = var.resource_group_name
    network_security_group_name = azurerm_network_security_group.aks.name
}

resource "azurerm_subnet_network_security_group_association" "aks" {
    subnet_id                 = azurerm_subnet.aks.id
    network_security_group_id = azurerm_network_security_group.aks.id
}

# Public IP for Azure Firewall (Standard SKU required)
resource "azurerm_public_ip" "azure_firewall" {
    count               = var.enable_azure_firewall ? 1 : 0
    name                = "${var.name_prefix}-fw-pip"
    location            = var.location
    resource_group_name = var.resource_group_name
    allocation_method   = "Static"
    sku                 = "Standard"
    tags                = var.tags
}

# Azure Firewall resource
resource "azurerm_firewall" "main" {
    count               = var.enable_azure_firewall ? 1 : 0
    name                = "${var.name_prefix}-fw"
    location            = var.location
    resource_group_name = var.resource_group_name
    sku_name            = "AZFW_VNet"
    sku_tier            = var.azure_firewall_sku

    ip_configuration {
        name                 = "ipconfig1"
        subnet_id            = azurerm_subnet.azure_firewall_subnet[0].id
        public_ip_address_id = azurerm_public_ip.azure_firewall[0].id
    }

    tags = var.tags
}

# Azure Firewall application rule collection (allow outbound HTTPS)
resource "azurerm_firewall_application_rule_collection" "allow_https" {
    count               = var.enable_azure_firewall ? 1 : 0
    name                = "${var.name_prefix}-fw-app-rules"
    azure_firewall_name = azurerm_firewall.main[0].name
    resource_group_name = var.resource_group_name
    priority            = 100
    action              = "Allow"

    rule {
        name             = "allow-https"
        source_addresses = ["*"]
        target_fqdns     = ["*"]
        protocol {
        port = 443
        type = "Https"
        }
    }
}

# UDR for forced tunneling via Azure Firewall / NVA (optional)
resource "azurerm_route_table" "main" {
    count               = var.enable_azure_firewall || var.firewall_private_ip != null ? 1 : 0
    name                = "rt-${var.name_prefix}-aks"
    location            = var.location
    resource_group_name = var.resource_group_name
    tags                = var.tags

    # The route table must be created after the VNet exists. Without this
    # depends_on, a full `terraform apply` creates the route table in parallel
    # with the VNet, and Azure's ARM API can reject the request due to
    # eventual-consistency validation. Using -target works because it
    # serializes creation; depends_on makes the full apply safe too.
    depends_on = [
        azurerm_virtual_network.main,
    ]
}

# Associate the AKS subnet with the route table. The association must be
# created after the default route exists so that AKS (outbound_type =
# userDefinedRouting) finds a valid 0.0.0.0/0 route when it validates the
# route table at cluster creation time.
resource "azurerm_subnet_route_table_association" "aks" {
    count          = var.enable_azure_firewall || var.firewall_private_ip != null ? 1 : 0
    subnet_id      = azurerm_subnet.aks.id
    route_table_id = azurerm_route_table.main[0].id

    depends_on = [
        azurerm_route.default_via_firewall,
    ]
}

resource "azurerm_route" "default_via_firewall" {
    count                  = var.enable_azure_firewall || var.firewall_private_ip != null ? 1 : 0
    name                   = "default-via-firewall"
    resource_group_name    = var.resource_group_name
    route_table_name       = azurerm_route_table.main[0].name
    address_prefix         = "0.0.0.0/0"
    next_hop_type          = "VirtualAppliance"
    next_hop_in_ip_address = try(var.enable_azure_firewall ? azurerm_firewall.main[0].ip_configuration[0].private_ip_address : var.firewall_private_ip, var.firewall_private_ip)
}