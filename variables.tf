# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                              INPUT VARIABLES                                 ║
# ║                                                                              ║
# ║  Configurable parameters for a Scaleway Edge Services pipeline.              ║
# ║  Variables are organized by theme with validation.                           ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# ==============================================================================
# Pipeline
# ==============================================================================

variable "name" {
  description = "Name of the pipeline. Must start with a letter, contain only letters, numbers and hyphens, and be 1 to 63 characters long."
  type        = string

  validation {
    condition     = can(regex("^[a-zA-Z][a-zA-Z0-9-]{0,62}$", var.name))
    error_message = "Pipeline name must start with a letter, contain only letters, numbers, and hyphens, and be 1-63 characters."
  }
}

variable "origin" {
  description = <<-EOT
    The origin the pipeline serves: exactly one of `s3` (an Object Storage bucket: `bucket_name`, `bucket_region`, `is_website`)
    or `lb` (a Load Balancer frontend: `lb_id` and `frontend_id` as zonal ids such as `fr-par-1/<uuid>`, `is_ssl` which must match
    the frontend, optional `domain_name` sent as Host header and `has_websocket`). Changing from `s3` to `lb` (or back) REPLACES the
    backend stage. Lock the origin down: Edge Services protects nothing if the origin stays directly reachable. A Load Balancer
    frontend needs an ACL matching `ips_edge_services` (the scaleway-lb module adds `match.ips_edge_services`). For a bucket,
    Edge Services could only read public-read objects (private content through the bucket website did NOT work in the 2026-11-28
    test), so the bucket holds only content meant to be public, and the bucket endpoint bypasses the CDN and the WAF. The module
    creates and changes neither the bucket nor the Load Balancer.
  EOT
  type = object({
    s3 = optional(object({
      bucket_name   = string
      bucket_region = string
      is_website    = optional(bool, false)
    }))
    lb = optional(object({
      lb_id         = string
      frontend_id   = string
      is_ssl        = bool
      domain_name   = optional(string)
      has_websocket = optional(bool, false)
    }))
  })

  validation {
    condition     = (var.origin.s3 == null) != (var.origin.lb == null)
    error_message = "origin must set exactly one of s3 or lb."
  }

  validation {
    condition     = var.origin.s3 == null || contains(["fr-par", "nl-ams", "pl-waw"], var.origin.s3.bucket_region)
    error_message = "bucket_region must be fr-par, nl-ams or pl-waw."
  }

  validation {
    condition     = var.origin.s3 == null || can(regex("^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", var.origin.s3.bucket_name))
    error_message = "bucket_name must be 3-63 characters: lowercase letters, digits, dots and hyphens."
  }

  validation {
    condition = var.origin.lb == null || alltrue([
      for id in [var.origin.lb.lb_id, var.origin.lb.frontend_id] :
      can(regex("^[a-z]{2}-[a-z]{3}-[0-9]+/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", id))
    ])
    error_message = "lb_id and frontend_id must be zonal ids such as fr-par-1/<uuid> (the id of scaleway_lb and scaleway_lb_frontend)."
  }
}

variable "project_id" {
  description = "Scaleway Project ID (UUID) in which the pipeline and its stages are created. `null` uses the default project of the provider configuration; the project actually used is exposed by the `project_id` output. Changing it REPLACES every resource of the module."
  type        = string
  default     = null

  validation {
    condition     = var.project_id == null || can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", var.project_id))
    error_message = "project_id must be a UUID."
  }
}

variable "description" {
  description = "Description of the pipeline. `null` sets none."
  type        = string
  default     = null
}

# ==============================================================================
# Stages
# ==============================================================================

variable "waf" {
  description = <<-EOT
    Web Application Firewall stage: `mode` (`enable` blocks, `log_only` only logs, `disable`), `paranoia_level` (1 to 4; higher
    classes more requests as malicious and gives false positives) and `exclusion_rule_ids` (OWASP CRS rule ids to exclude).
    Enabled by default in mode `enable` at level 1 (secure default of the module, not the server default); `null` removes the
    stage (the `waf_not_enforcing` check warns). A WAF needs a TLS or a cache stage in front of it. The WAF sits behind the
    cache: cached responses are not inspected again.
  EOT
  type = object({
    mode               = optional(string, "enable")
    paranoia_level     = optional(number, 1)
    exclusion_rule_ids = optional(list(number), [])
  })
  default = {}

  # DEVIATION(terraform-variables): mode `enable` and paranoia level 1 are module decisions (secure by default), not what the
  # server applies when the argument is omitted; see design.md.
  validation {
    condition     = var.waf == null || contains(["log_only", "enable", "disable"], var.waf.mode)
    error_message = "waf.mode must be log_only, enable or disable."
  }

  validation {
    condition     = var.waf == null || (var.waf.paranoia_level == floor(var.waf.paranoia_level) && var.waf.paranoia_level >= 1 && var.waf.paranoia_level <= 4)
    error_message = "waf.paranoia_level must be a whole number from 1 to 4."
  }

  validation {
    condition = var.waf == null || (
      length(var.waf.exclusion_rule_ids) == length(distinct(var.waf.exclusion_rule_ids)) &&
      alltrue([for id in var.waf.exclusion_rule_ids : id == floor(id) && id >= 1])
    )
    error_message = "waf.exclusion_rule_ids must be unique whole numbers of at least 1 (OWASP CRS rule ids)."
  }
}

variable "cache" {
  description = "Cache stage: `ttl` (seconds, whole number of at least 1; the provider default 3600) and `include_cookies` (store responses to requests with cookies). `null` removes the stage."
  type = object({
    ttl             = optional(number, 3600)
    include_cookies = optional(bool, false)
  })
  default = {}

  validation {
    condition     = var.cache == null || (var.cache.ttl == floor(var.cache.ttl) && var.cache.ttl >= 1)
    error_message = "cache.ttl must be a whole number of seconds, at least 1."
  }
}

variable "tls" {
  description = <<-EOT
    TLS stage. By default Scaleway generates and renews a Let's Encrypt certificate (`managed_certificate = true`). For a custom
    certificate set `managed_certificate = false` and `secret_ids` to Secret Manager secret ids of a certificate
    (`<region>/<uuid>`, the region is the one of the provider); the module never takes a PEM. `null` removes the stage:
    custom domains are then served over plain HTTP (the `tls_disabled` check warns).
  EOT
  type = object({
    managed_certificate = optional(bool, true)
    secret_ids          = optional(list(string), [])
  })
  default = {}

  # DEVIATION(terraform-variables): the TLS stage with a managed certificate exists by default (secure by default).
  validation {
    condition = var.tls == null || alltrue([
      for id in var.tls.secret_ids :
      can(regex("^[a-z]{2}-[a-z]{3}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", id))
    ])
    error_message = "tls.secret_ids must be Secret Manager secret ids such as fr-par/<uuid>; never pass a certificate."
  }
}

variable "dns" {
  description = <<-EOT
    DNS stage (always present, it is the head of the pipeline): `fqdns` are custom domains (unique, lowercase), empty serves the
    default endpoint (`default_fqdn` output) only. The module creates no DNS record: point a CNAME of each domain at
    `default_fqdn` yourself, and remove it yourself when the module is destroyed (a dangling CNAME is a subdomain-takeover risk).
    `wildcard_domain` serves the subdomains too; it needs a custom certificate and a plan other than starter.
  EOT
  type = object({
    fqdns           = optional(list(string), [])
    wildcard_domain = optional(bool, false)
  })
  default  = {}
  nullable = false

  validation {
    condition = (
      length(var.dns.fqdns) == length(distinct(var.dns.fqdns)) &&
      alltrue([for f in var.dns.fqdns : can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,}$", f)) && length(f) <= 253])
    )
    error_message = "dns.fqdns must be unique, lowercase fully qualified domain names such as cdn.example.com."
  }
}

# ==============================================================================
# Subscription plan
# ==============================================================================

variable "plan_name" {
  description = <<-EOT
    Edge Services subscription plan of the PROJECT (`starter`, `professional` or `advanced`), billed monthly. `null` (default)
    manages no plan. Setting it selects the plan and overwrites an existing subscription (import it first with
    `import { id = "<project_id>/<plan_name>" }` to manage it); changing it re-selects the plan (an upgrade or a downgrade);
    setting it back to `null` or destroying the module UNSUBSCRIBES THE WHOLE PROJECT, including pipelines of other modules.
    Only one module instance per project may set it.
  EOT
  type        = string
  default     = null

  validation {
    condition     = var.plan_name == null || contains(["starter", "professional", "advanced"], var.plan_name)
    error_message = "plan_name must be one of starter, professional, advanced."
  }
}
