variable "subscription_id" {
  description = "Explicitly selected Azure subscription ID."
  type        = string
}

variable "location" {
  description = "Azure region for the state storage account."
  type        = string
  default     = "eastus"
}

variable "state_resource_group_name" {
  description = "Name of the separate resource group for Terraform state."
  type        = string
}

variable "state_storage_account_name" {
  description = "Globally unique storage account name, 3-24 lowercase letters and digits."
  type        = string
  validation {
    condition     = can(regex("^[a-z0-9]{3,24}$", var.state_storage_account_name))
    error_message = "Use 3-24 lowercase letters or digits."
  }
}
