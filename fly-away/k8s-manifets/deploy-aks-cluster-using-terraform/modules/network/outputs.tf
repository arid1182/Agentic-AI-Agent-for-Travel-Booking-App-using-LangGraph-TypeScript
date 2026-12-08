output "vnet_id" { value = azurerm_virtual_network.main.id }
output "vnet_name" { value = azurerm_virtual_network.main.name }
output "aks_subnet_id" { value = azurerm_subnet.aks.id }
output "api_server_subnet_id" { value = var.enable_api_server_subnet ? azurerm_subnet.api[0].id : null }

output "azure_firewall_private_ip" {
  value = var.enable_azure_firewall ? azurerm_firewall.main[0].ip_configuration[0].private_ip_address : null
}

output "azure_firewall_public_ip" {
  value = var.enable_azure_firewall ? azurerm_public_ip.azure_firewall[0].ip_address : null
}
