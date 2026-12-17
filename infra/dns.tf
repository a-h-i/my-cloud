data "aws_route53_zone" "main" {
  name = "ahm3dhisham.com"
}

resource "aws_route53_record" "wiki" {
  count = var.server_ipv4 == null ? 0 : 1

  zone_id = data.aws_route53_zone.main.zone_id
  name    = "wiki.${data.aws_route53_zone.main.name}"
  type    = "A"
  ttl     = 300
  records = [var.server_ipv4]
}
