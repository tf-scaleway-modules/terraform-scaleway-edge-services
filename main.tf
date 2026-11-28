# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                          EDGE SERVICES PIPELINE                              ║
# ║                                                                              ║
# ║  One pipeline and its chained stages (dns -> tls -> cache -> waf -> backend), ║
# ║  the head stage, and an optional project-level subscription plan.            ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# Project-level singleton, billed monthly. Only with plan_name; destroying it
# unsubscribes the whole project.
# DEVIATION(terraform-security): creating it overwrites an existing subscription and the module cannot
# detect that at plan time (no plan data source in the provider); see design.md and SECURITY.md.
resource "scaleway_edge_services_plan" "this" {
  for_each = local.plan

  name       = each.value
  project_id = var.project_id
}

resource "scaleway_edge_services_pipeline" "this" {
  name        = var.name
  description = var.description
  project_id  = var.project_id

  # The subscription exists before the pipeline and is removed after it.
  depends_on = [scaleway_edge_services_plan.this]
}

resource "scaleway_edge_services_backend_stage" "this" {
  pipeline_id = scaleway_edge_services_pipeline.this.id
  project_id  = var.project_id

  dynamic "s3_backend_config" {
    for_each = var.origin.s3 == null ? [] : [var.origin.s3]

    content {
      bucket_name   = s3_backend_config.value.bucket_name
      bucket_region = s3_backend_config.value.bucket_region
      is_website    = s3_backend_config.value.is_website
    }
  }

  dynamic "lb_backend_config" {
    for_each = var.origin.lb == null ? [] : [var.origin.lb]

    content {
      lb_config {
        id            = lb_backend_config.value.lb_id
        frontend_id   = lb_backend_config.value.frontend_id
        is_ssl        = lb_backend_config.value.is_ssl
        domain_name   = lb_backend_config.value.domain_name
        has_websocket = lb_backend_config.value.has_websocket
      }
    }
  }
}

resource "scaleway_edge_services_waf_stage" "this" {
  for_each = local.waf

  pipeline_id      = scaleway_edge_services_pipeline.this.id
  project_id       = var.project_id
  backend_stage_id = local.backend_id
  mode             = each.value.mode
  paranoia_level   = each.value.paranoia_level

  dynamic "exclusion_rules" {
    for_each = local.exclusion_rule_ids

    content {
      rule_id = exclusion_rules.value
    }
  }
}

resource "scaleway_edge_services_cache_stage" "this" {
  for_each = local.cache

  pipeline_id      = scaleway_edge_services_pipeline.this.id
  project_id       = var.project_id
  fallback_ttl     = each.value.ttl
  include_cookies  = each.value.include_cookies
  waf_stage_id     = local.cache_next.waf_stage_id
  backend_stage_id = local.cache_next.backend_stage_id
}

resource "scaleway_edge_services_tls_stage" "this" {
  for_each = local.tls

  pipeline_id         = scaleway_edge_services_pipeline.this.id
  project_id          = var.project_id
  managed_certificate = each.value.managed_certificate
  cache_stage_id      = local.tls_next.cache_stage_id
  waf_stage_id        = local.tls_next.waf_stage_id
  backend_stage_id    = local.tls_next.backend_stage_id

  dynamic "secrets" {
    for_each = each.value.secret_ids

    content {
      secret_id = secrets.value
    }
  }

  lifecycle {
    precondition {
      condition     = !each.value.managed_certificate || length(each.value.secret_ids) == 0
      error_message = "tls.managed_certificate = true cannot be combined with tls.secret_ids: set managed_certificate = false to use a custom certificate."
    }

    precondition {
      condition     = each.value.managed_certificate || length(each.value.secret_ids) > 0
      error_message = "A TLS stage needs a managed certificate or at least one secret in tls.secret_ids."
    }
  }
}

# The DNS stage is always present: it is the head of the pipeline.
resource "scaleway_edge_services_dns_stage" "this" {
  pipeline_id      = scaleway_edge_services_pipeline.this.id
  project_id       = var.project_id
  fqdns            = length(var.dns.fqdns) == 0 ? null : var.dns.fqdns
  wildcard_domain  = var.dns.wildcard_domain
  tls_stage_id     = local.dns_next.tls_stage_id
  cache_stage_id   = local.dns_next.cache_stage_id
  backend_stage_id = local.dns_next.backend_stage_id

  lifecycle {
    precondition {
      condition     = !local.has_waf || local.has_cache || local.has_tls
      error_message = "The WAF stage needs a TLS or a cache stage in front of it (the DNS stage cannot point at a WAF stage): keep tls or cache, or set waf = null."
    }

    precondition {
      condition     = !var.dns.wildcard_domain || length(var.dns.fqdns) > 0
      error_message = "dns.wildcard_domain needs at least one entry in dns.fqdns."
    }

    precondition {
      condition     = !var.dns.wildcard_domain || (local.has_tls && !try(var.tls.managed_certificate, true))
      error_message = "dns.wildcard_domain needs a custom certificate: set tls = { managed_certificate = false, secret_ids = [...] }."
    }

    precondition {
      condition     = !var.dns.wildcard_domain || var.plan_name != "starter"
      error_message = "Wildcard domains are not included in the starter plan: use professional or advanced."
    }
  }
}

# Without a head stage the pipeline serves no traffic. Removed before the DNS stage on destroy.
resource "scaleway_edge_services_head_stage" "this" {
  pipeline_id   = scaleway_edge_services_pipeline.this.id
  head_stage_id = scaleway_edge_services_dns_stage.this.id
}
