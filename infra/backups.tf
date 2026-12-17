locals {
  day = 24 * 60 * 60

  backup_buckets = {
    production = { name = "a-h-i-cloud-backup", lock_days = 14, delete_days = 15 }
    test       = { name = "a-h-i-cloud-backup-test", lock_days = 1, delete_days = 2 }
  }
}

resource "cloudflare_r2_bucket" "backup" {
  for_each = local.backup_buckets

  account_id   = var.cloudflare_account_id
  name         = each.value.name
  jurisdiction = "eu"

  lifecycle {
    prevent_destroy = true
  }
}

resource "cloudflare_r2_bucket_lock" "backup" {
  for_each = local.backup_buckets

  account_id   = var.cloudflare_account_id
  bucket_name  = cloudflare_r2_bucket.backup[each.key].name
  jurisdiction = "eu"

  rules = [{
    id      = "keep-backups"
    enabled = true
    prefix  = ""
    condition = {
      type            = "Age"
      max_age_seconds = each.value.lock_days * local.day
    }
  }]
}

resource "cloudflare_r2_bucket_lifecycle" "backup" {
  for_each = local.backup_buckets

  account_id   = var.cloudflare_account_id
  bucket_name  = cloudflare_r2_bucket.backup[each.key].name
  jurisdiction = "eu"

  rules = [{
    id         = "expire-backups"
    enabled    = true
    conditions = { prefix = "" }
    delete_objects_transition = {
      condition = { type = "Age", max_age = each.value.delete_days * local.day }
    }
    abort_multipart_uploads_transition = {
      condition = { type = "Age", max_age = local.day }
    }
  }]
}
