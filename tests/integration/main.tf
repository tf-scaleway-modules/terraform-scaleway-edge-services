# Integration fixture (terraform-testing): applies the module to a real
# Scaleway account. Run by run.sh, never by `tofu test`; names carry a unique
# run suffix so leftovers of an aborted run never collide with the next one.
# Scenario: a private bucket with one test object as origin, the starter plan,
# a pipeline with WAF, cache, managed TLS and the custom domain
# edge-<suffix>.edge.tfmod-it.leminnov.net (CNAME created here, in the only DNS
# zone and sub-tree the test may touch).

variable "suffix" {
  description = "Unique run suffix, appended to every name."
  type        = string
}

variable "origin_mode" {
  description = "How the bucket is served: `object_acl` (the bucket stays private, public-read on the single test object: the only variant Edge Services could read in the 2026-11-28 tests) or `website` (bucket website, private object: Edge got AccessDenied)."
  type        = string
  default     = "object_acl"

  validation {
    condition     = contains(["website", "object_acl"], var.origin_mode)
    error_message = "origin_mode must be website or object_acl."
  }
}

locals {
  prefix      = "tfmod-edge-services-it-${var.suffix}"
  zone        = "leminnov.net"
  record_name = "edge-${var.suffix}.edge.tfmod-it"
  fqdn        = "${local.record_name}.${local.zone}"
  website     = var.origin_mode == "website"
}

resource "scaleway_object_bucket" "this" {
  name = local.prefix
  tags = { purpose = "module-test" }
}

resource "scaleway_object_bucket_website_configuration" "this" {
  count = local.website ? 1 : 0

  bucket = scaleway_object_bucket.this.name

  index_document {
    suffix = "index.html"
  }
}

resource "scaleway_object" "index" {
  bucket       = scaleway_object_bucket.this.name
  key          = "index.html"
  content      = "tfmod-edge-services-it ${var.suffix}\n"
  content_type = "text/plain"
  visibility   = local.website ? "private" : "public-read"
}

module "edge" {
  source = "../.."

  name        = local.prefix
  description = "Integration test (purpose=module-test)"
  plan_name   = "starter"

  origin = {
    s3 = {
      bucket_name   = scaleway_object_bucket.this.name
      bucket_region = "fr-par"
      is_website    = local.website
    }
  }

  # Unsorted on purpose: the empty second plan proves the sorted order is read back.
  waf   = { mode = "enable", paranoia_level = 1, exclusion_rule_ids = [942100, 920350] }
  cache = { ttl = 300 }
  tls   = { managed_certificate = true }
  dns   = { fqdns = [local.fqdn] }

  # The website configuration must exist before the pipeline reads the bucket.
  depends_on = [scaleway_object_bucket_website_configuration.this, scaleway_object.index]
}

resource "scaleway_domain_record" "cname" {
  dns_zone = local.zone
  name     = local.record_name
  type     = "CNAME"
  data     = "${module.edge.default_fqdn}."
  ttl      = 60
}
