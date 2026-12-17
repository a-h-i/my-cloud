variable "state_passphrase" {
  type        = string
  sensitive   = true
  description = "Encrypts the state and plan files."
}

variable "cloudflare_account_id" {
  type = string
}

variable "route53_access_key_id" {
  type      = string
  sensitive = true
}

variable "route53_secret_access_key" {
  type      = string
  sensitive = true
}

variable "server_ipv4" {
  type        = string
  default     = null
  description = "Address of the wiki's DNS record; no record while unset."
}
