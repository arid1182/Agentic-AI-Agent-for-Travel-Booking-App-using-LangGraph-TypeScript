variable "name_prefix" { type = string }
variable "location" { type = string }
variable "resource_group_name" { type = string }
variable "address_space" { type = string }
variable "aks_subnet_cidr" { type = string }
variable "api_subnet_cidr" { type = string }
variable "firewall_private_ip" { 
    type = string 
    default = null 
    }
variable "enable_api_server_subnet" { 
    type = bool
    default = true 
    }
variable "tags" { 
    type = map(string)
    default = {} 
    }

variable "enable_azure_firewall" {
  description = "Deploy and manage an Azure Firewall in this VNet for egress control."
  type        = bool
  default     = false
}

variable "azure_firewall_subnet_cidr" {
  description = "CIDR for the dedicated AzureFirewallSubnet (minimum /26)."
  type        = string
  default     = "10.100.3.0/26"
}

variable "azure_firewall_sku" {
  description = "Azure Firewall SKU tier."
  type        = string
  default     = "Standard"
  validation {
    condition     = contains(["Basic", "Standard", "Premium"], var.azure_firewall_sku)
    error_message = "SKU must be Basic, Standard, or Premium."
  }
}