resource "azurerm_maintenance_configuration" "weekly" {
  name                     = "mc-weekly-sat-0200"
  resource_group_name      = local.rg
  location                 = local.location
  scope                    = "InGuestPatch"
  in_guest_user_patch_mode = "User"
  tags                     = local.tags

  window {
    start_date_time = "2026-12-19 02:00"
    duration        = "03:00"
    time_zone       = "Eastern Standard Time"
    recur_every     = "1Week Saturday"
  }

  install_patches {
    reboot = "IfRequired"
    windows {
      classifications_to_include = ["Critical", "Security"]
    }
    linux {
      classifications_to_include = ["Critical", "Security"]
    }
  }
}

resource "azurerm_maintenance_assignment_virtual_machine" "app01" {
  location                     = local.location
  maintenance_configuration_id = azurerm_maintenance_configuration.weekly.id
  virtual_machine_id           = azurerm_windows_virtual_machine.app01.id
}

resource "azurerm_maintenance_assignment_virtual_machine" "web01" {
  location                     = local.location
  maintenance_configuration_id = azurerm_maintenance_configuration.weekly.id
  virtual_machine_id           = azurerm_linux_virtual_machine.web01.id
}