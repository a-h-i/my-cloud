locals {
  minute = 60
  hour   = 60 * 60

  # Each check expects a ping on its schedule, or every so many seconds, and alerts after the grace time.
  checks = {
    archiving     = { every = 5 * local.minute, grace = 10 * local.minute, desc = "Log files reach R2 and the disk has room" }
    wiki          = { every = 5 * local.minute, grace = 10 * local.minute, desc = "The wiki answers over HTTPS" }
    apply         = { every = local.hour, grace = 2 * local.hour, desc = "The server applies main" }
    base-backup   = { schedule = "0 2 * * *", grace = 2 * local.hour, desc = "Daily full backup" }
    os            = { schedule = "0 12 * * *", grace = 2 * local.hour, desc = "System updates work and Fedora is supported" }
    restore-check = { schedule = "30 4 * * 0", grace = 3 * local.hour, desc = "Weekly test restore" }
  }
}

data "healthchecksio_channel" "email" {
  kind = "email"
}

resource "healthchecksio_check" "server" {
  for_each = local.checks

  name     = each.key
  slug     = each.key
  desc     = each.value.desc
  timeout  = lookup(each.value, "every", null)
  schedule = lookup(each.value, "schedule", null)
  timezone = contains(keys(each.value), "schedule") ? "UTC" : null
  grace    = each.value.grace
  channels = [data.healthchecksio_channel.email.id]
}
