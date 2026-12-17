variable "admin_username" {
  type    = string
  default = "labadmin"
}

variable "admin_password" {
  type      = string
  sensitive = true
}

variable "my_ip" {
  type        = string
  description = "Your public IPv4 in CIDR form, e.g. 203.0.113.10/32"
}

variable "vm_size" {
  type    = string
  default = "Standard_D2s_v6"
}

variable "alert_email" {
  type        = string
  description = "Where alert emails go"
}

variable "disk_free_threshold" {
  type    = number
  default = 15
}
variable "app_team_group_object_id" {
  type        = string
  description = "Object ID of the Entra group grp-app-team-operators"
  default     = "2d8a6cf8-f4a5-4395-85f9-72a3df14e2cc"
}