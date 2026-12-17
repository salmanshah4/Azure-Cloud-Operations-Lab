# REQ-5512: app team can view, start and restart vm-win-app01 and read its logs.
# Contributor was declined: it would allow deleting the VM and changing the NSG.

data "azurerm_role_definition" "vm_operator" {
  name  = "VM Operator - Day2Ops"
  scope = data.azurerm_resource_group.lab.id
}

resource "azurerm_role_assignment" "app_team_vm" {
  scope              = azurerm_windows_virtual_machine.app01.id
  role_definition_id = data.azurerm_role_definition.vm_operator.id
  principal_id       = var.app_team_group_object_id
  principal_type     = "Group"
}

resource "azurerm_role_assignment" "app_team_logs" {
  scope                = azurerm_log_analytics_workspace.law.id
  role_definition_name = "Log Analytics Reader"
  principal_id         = var.app_team_group_object_id
  principal_type       = "Group"
}