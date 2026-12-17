output "backup_buckets" {
  value = { for key, bucket in cloudflare_r2_bucket.backup : key => bucket.name }
}
