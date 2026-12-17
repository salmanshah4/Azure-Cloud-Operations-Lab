# FIN-0907: block new resources that are missing a required tag.
# Existing resources were already compliant (tags set in code since Part 2).
locals {
  required_tags = ["owner", "costcenter"]
}

resource "azurerm_resource_group_policy_assignment" "require_tag" {
  for_each             = toset(local.required_tags)
  name                 = "require-tag-${each.value}"
  resource_group_id    = data.azurerm_resource_group.lab.id
  policy_definition_id = "/providers/Microsoft.Authorization/policyDefinitions/871b6d14-10aa-478d-b590-94f262ecfa99" # built-in: Require a tag on resources

  parameters = jsonencode({
    tagName = { value = each.value }
  })
}