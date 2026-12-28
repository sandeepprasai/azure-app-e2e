variable "subscription_id" {
  description = "Explicitly selected Azure subscription ID."
  type        = string
}

variable "app_resource_group_name" {
  description = "Existing resource group dedicated to the app."
  type        = string
}

variable "app_name" {
  description = "Globally unique App Service name, limited to 55 characters to leave room for the plan suffix."
  type        = string
  validation {
    condition     = can(regex("^[a-zA-Z0-9][a-zA-Z0-9-]{0,53}[a-zA-Z0-9]$", var.app_name))
    error_message = "Use 2-55 letters, digits or hyphens; start and end with a letter or digit."
  }
}

variable "sku_name" {
  description = "Linux App Service plan SKU; availability and cost vary."
  type        = string
  default     = "B1"
}
