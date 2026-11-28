# Complete: a private bucket whose single object is served through a pipeline with WAF
# exclusion rules, cache, a managed certificate and an optional custom domain whose CNAME is
# created here (the module never creates DNS).
#
# Origin limitation (verified, see README): Edge Services can only read objects that are
# public-read, so the bucket holds ONLY content meant to be public; the bucket itself stays
# private. Put anything else in another bucket.
#
# Cost warning: setting plan_name subscribes the Edge Services plan of the WHOLE
# PROJECT (billed monthly; the destroy unsubscribes the whole project).

variable "name" {
  description = "Name of the pipeline and of the bucket (the bucket name must be unique in Object Storage)."
  type        = string
}

variable "plan_name" {
  description = "Edge Services plan of the project (starter, professional, advanced), or null when the project is already subscribed. Subscribing is billed monthly; destroying unsubscribes the whole project."
  type        = string
  default     = null
}

variable "domain" {
  description = "Custom domain: the DNS zone you manage and the record name inside it (the FQDN is <record_name>.<zone>). null serves the default endpoint only. The CNAME created here is removed with this example; with your own configuration, removing it is your job."
  type = object({
    zone        = string
    record_name = string
  })
  default = null
}

resource "scaleway_object_bucket" "this" {
  name = var.name
  tags = { purpose = "module-test" }
}

resource "scaleway_object" "index" {
  bucket       = scaleway_object_bucket.this.name
  key          = "index.html"
  content      = "<html><body>edge-services module test</body></html>"
  content_type = "text/html"
  visibility   = "public-read" # public content only: Edge Services cannot read private objects
}

locals {
  fqdn = var.domain == null ? null : "${var.domain.record_name}.${var.domain.zone}"
}

module "edge" {
  source = "../../"

  name        = var.name
  description = "Module example (purpose=module-test)"
  plan_name   = var.plan_name

  origin = {
    s3 = {
      bucket_name   = scaleway_object.index.bucket
      bucket_region = "fr-par"
    }
  }

  waf   = { mode = "enable", paranoia_level = 1, exclusion_rule_ids = [942100, 920350] }
  cache = { ttl = 600 }
  tls   = { managed_certificate = true }
  dns   = { fqdns = local.fqdn == null ? [] : [local.fqdn] }
}

resource "scaleway_domain_record" "cname" {
  count = var.domain == null ? 0 : 1

  dns_zone = var.domain.zone
  name     = var.domain.record_name
  type     = "CNAME"
  data     = "${module.edge.default_fqdn}."
  ttl      = 300
}
