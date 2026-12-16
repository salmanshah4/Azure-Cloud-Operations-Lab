resource "azurerm_automation_account" "ops" {
  name                = "aa-day2ops-syed"
  resource_group_name = local.rg
  location            = local.location
  sku_name            = "Basic"
  tags                = local.tags

  identity {
    type = "SystemAssigned"
  }
}

resource "azurerm_automation_runbook" "cleanup" {
  name                    = "Clear-TempFiles"
  resource_group_name     = local.rg
  location                = local.location
  automation_account_name = azurerm_automation_account.ops.name
  runbook_type            = "PowerShell72"
  log_progress            = true
  log_verbose             = false
  content                 = file("${path.module}/../runbooks/Clear-TempFiles.ps1")
  tags                    = local.tags

  # Azure reports PowerShell 7.2 runbooks back as "PowerShell", which
  # Terraform reads as drift and forces a replacement on every plan.
  lifecycle {
    ignore_changes = [runbook_type]
  }
}

resource "azurerm_automation_webhook" "cleanup" {
  name                    = "wh-clear-temp"
  resource_group_name     = local.rg
  automation_account_name = azurerm_automation_account.ops.name
  runbook_name            = azurerm_automation_runbook.cleanup.name
  expiry_time             = "2027-12-01T00:00:00Z"
  enabled                 = true
}

# The runbook may run commands on this one VM, nothing else
resource "azurerm_role_assignment" "aa_vm" {
  scope                = azurerm_windows_virtual_machine.app01.id
  role_definition_name = "Virtual Machine Contributor"
  principal_id         = azurerm_automation_account.ops.identity[0].principal_id
}