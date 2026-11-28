# Stage chain: dns -> tls -> cache -> waf -> backend. Each stage points at the
# next stage that exists, with exactly one next-stage argument set (the others
# stay null: the provider treats them as conflicting and as computed).
# Presence comes from the inputs, so the pointers are known at plan time.

locals {
  waf   = var.waf == null ? {} : { this = var.waf }
  cache = var.cache == null ? {} : { this = var.cache }
  tls   = var.tls == null ? {} : { this = var.tls }
  plan  = var.plan_name == null ? {} : { this = var.plan_name }

  has_waf   = var.waf != null
  has_cache = var.cache != null
  has_tls   = var.tls != null

  backend_id = scaleway_edge_services_backend_stage.this.id
  waf_id     = one([for s in scaleway_edge_services_waf_stage.this : s.id])
  cache_id   = one([for s in scaleway_edge_services_cache_stage.this : s.id])
  tls_id     = one([for s in scaleway_edge_services_tls_stage.this : s.id])

  cache_next = {
    waf_stage_id     = local.has_waf ? local.waf_id : null
    backend_stage_id = local.has_waf ? null : local.backend_id
  }

  tls_next = {
    cache_stage_id   = local.has_cache ? local.cache_id : null
    waf_stage_id     = !local.has_cache && local.has_waf ? local.waf_id : null
    backend_stage_id = !local.has_cache && !local.has_waf ? local.backend_id : null
  }

  dns_next = {
    tls_stage_id     = local.has_tls ? local.tls_id : null
    cache_stage_id   = !local.has_tls && local.has_cache ? local.cache_id : null
    backend_stage_id = !local.has_tls && !local.has_cache ? local.backend_id : null
  }

  # The server returns the exclusion rules in a stable order: send them sorted.
  exclusion_rule_ids = var.waf == null ? [] : [
    for s in sort([for id in var.waf.exclusion_rule_ids : format("%010d", id)]) : tonumber(s)
  ]

  # The API leaves default_fqdn empty on a DNS stage with custom domains, while the
  # default endpoint <pipeline id>.svc.edge.scw.cloud keeps working: it is the CNAME target.
  default_fqdn = coalesce(scaleway_edge_services_dns_stage.this.default_fqdn, "${scaleway_edge_services_pipeline.this.id}.svc.edge.scw.cloud")
}
