mock_provider "scaleway" {
  mock_resource "scaleway_edge_services_pipeline" {
    defaults = {
      id     = "aaaaaaaa-0000-0000-0000-000000000001"
      status = "ready"
    }
  }
  mock_resource "scaleway_edge_services_backend_stage" {
    defaults = { id = "aaaaaaaa-0000-0000-0000-00000000000b" }
  }
  mock_resource "scaleway_edge_services_waf_stage" {
    defaults = { id = "aaaaaaaa-0000-0000-0000-00000000000f" }
  }
  mock_resource "scaleway_edge_services_cache_stage" {
    defaults = {
      id = "aaaaaaaa-0000-0000-0000-00000000000c"
    }
  }
  mock_resource "scaleway_edge_services_tls_stage" {
    defaults = {
      id                     = "aaaaaaaa-0000-0000-0000-00000000000a"
      certificate_expires_at = "2027-01-01T00:00:00Z"
    }
  }
  mock_resource "scaleway_edge_services_dns_stage" {
    defaults = {
      id           = "aaaaaaaa-0000-0000-0000-00000000000d"
      default_fqdn = "abc123.pipeline.edge.scw.cloud"
    }
  }
}

variables {
  name   = "test-edge"
  origin = { s3 = { bucket_name = "assets", bucket_region = "fr-par" } }
}

# ------------------------------------------------------------------------------
# Happy paths and the stage chain (apply on the mock provider: ids are known)
# ------------------------------------------------------------------------------

run "defaults_full_chain" {
  command = apply

  assert {
    condition = (
      scaleway_edge_services_pipeline.this.name == "test-edge" &&
      scaleway_edge_services_dns_stage.this.tls_stage_id == "aaaaaaaa-0000-0000-0000-00000000000a" &&
      scaleway_edge_services_tls_stage.this["this"].cache_stage_id == "aaaaaaaa-0000-0000-0000-00000000000c" &&
      scaleway_edge_services_cache_stage.this["this"].waf_stage_id == "aaaaaaaa-0000-0000-0000-00000000000f" &&
      scaleway_edge_services_waf_stage.this["this"].backend_stage_id == "aaaaaaaa-0000-0000-0000-00000000000b" &&
      scaleway_edge_services_head_stage.this.head_stage_id == "aaaaaaaa-0000-0000-0000-00000000000d"
    )
    error_message = "Default chain: dns -> tls -> cache -> waf -> backend, head stage is the DNS stage"
  }

  assert {
    condition = (
      scaleway_edge_services_waf_stage.this["this"].mode == "enable" &&
      scaleway_edge_services_waf_stage.this["this"].paranoia_level == 1 &&
      scaleway_edge_services_tls_stage.this["this"].managed_certificate &&
      scaleway_edge_services_cache_stage.this["this"].fallback_ttl == 3600 &&
      length(scaleway_edge_services_plan.this) == 0
    )
    error_message = "Secure defaults: WAF enable level 1, managed certificate, TTL 3600, no plan"
  }
}

run "s3_origin_arguments" {
  command = plan

  assert {
    condition = (
      scaleway_edge_services_backend_stage.this.s3_backend_config[0].bucket_name == "assets" &&
      scaleway_edge_services_backend_stage.this.s3_backend_config[0].bucket_region == "fr-par" &&
      !scaleway_edge_services_backend_stage.this.s3_backend_config[0].is_website &&
      length(scaleway_edge_services_backend_stage.this.lb_backend_config) == 0
    )
    error_message = "S3 origin sent with is_website false"
  }
}

run "lb_origin_arguments" {
  command = plan

  variables {
    origin = { lb = { lb_id = "fr-par-1/11111111-2222-3333-4444-555555555555", frontend_id = "fr-par-1/66666666-7777-8888-9999-000000000000", is_ssl = true, domain_name = "origin.example.com" } }
  }

  assert {
    condition = (
      scaleway_edge_services_backend_stage.this.lb_backend_config[0].lb_config[0].id == "fr-par-1/11111111-2222-3333-4444-555555555555" &&
      scaleway_edge_services_backend_stage.this.lb_backend_config[0].lb_config[0].is_ssl &&
      scaleway_edge_services_backend_stage.this.lb_backend_config[0].lb_config[0].domain_name == "origin.example.com" &&
      length(scaleway_edge_services_backend_stage.this.s3_backend_config) == 0
    )
    error_message = "LB origin sent"
  }
}

run "no_cache_tls_points_at_waf" {
  command = apply

  variables {
    cache = null
  }

  assert {
    condition = (
      length(scaleway_edge_services_cache_stage.this) == 0 &&
      scaleway_edge_services_tls_stage.this["this"].waf_stage_id == "aaaaaaaa-0000-0000-0000-00000000000f"
    )
    error_message = "Without cache the TLS stage points at the WAF stage"
  }
}

run "no_waf_cache_points_at_backend" {
  command = apply

  variables {
    waf = null
  }

  assert {
    condition = (
      length(scaleway_edge_services_waf_stage.this) == 0 &&
      scaleway_edge_services_cache_stage.this["this"].backend_stage_id == "aaaaaaaa-0000-0000-0000-00000000000b"
    )
    error_message = "Without WAF the cache stage points at the backend"
  }

  expect_failures = [check.waf_not_enforcing]
}

run "no_tls_dns_points_at_cache" {
  command = apply

  variables {
    tls = null
  }

  assert {
    condition = (
      length(scaleway_edge_services_tls_stage.this) == 0 &&
      scaleway_edge_services_dns_stage.this.cache_stage_id == "aaaaaaaa-0000-0000-0000-00000000000c"
    )
    error_message = "Without TLS the DNS stage points at the cache stage"
  }
}

run "waf_behind_tls_only" {
  command = apply

  variables {
    cache = null
  }

  assert {
    condition     = scaleway_edge_services_waf_stage.this["this"].backend_stage_id == "aaaaaaaa-0000-0000-0000-00000000000b"
    error_message = "WAF behind TLS only points at the backend"
  }
}

run "backend_only" {
  command = apply

  variables {
    waf   = null
    cache = null
    tls   = null
  }

  assert {
    condition = (
      scaleway_edge_services_dns_stage.this.backend_stage_id == "aaaaaaaa-0000-0000-0000-00000000000b" &&
      output.waf_stage_id == null &&
      output.cache_stage_id == null &&
      output.tls_stage_id == null &&
      output.certificate_expires_at == null
    )
    error_message = "Backend only: DNS points at the backend, absent stage outputs are null"
  }

  expect_failures = [check.waf_not_enforcing]
}

run "waf_without_tls_or_cache_rejected" {
  command = plan

  variables {
    cache = null
    tls   = null
  }

  expect_failures = [scaleway_edge_services_dns_stage.this]
}

run "custom_certificate" {
  command = plan

  variables {
    tls = { managed_certificate = false, secret_ids = ["fr-par/11111111-2222-3333-4444-555555555555"] }
  }

  assert {
    condition = (
      !scaleway_edge_services_tls_stage.this["this"].managed_certificate &&
      length(scaleway_edge_services_tls_stage.this["this"].secrets) == 1
    )
    error_message = "Custom certificate sent as a secret id"
  }
}

run "waf_log_only_with_sorted_exclusions" {
  command = plan

  variables {
    waf = { mode = "log_only", paranoia_level = 2, exclusion_rule_ids = [942100, 920350] }
  }

  assert {
    condition = (
      scaleway_edge_services_waf_stage.this["this"].mode == "log_only" &&
      scaleway_edge_services_waf_stage.this["this"].paranoia_level == 2 &&
      [for r in scaleway_edge_services_waf_stage.this["this"].exclusion_rules : r.rule_id] == [920350, 942100]
    )
    error_message = "WAF mode, level and exclusion rules sent sorted ascending"
  }

  expect_failures = [check.waf_not_enforcing]
}

run "cache_settings" {
  command = plan

  variables {
    cache = { ttl = 60, include_cookies = true }
  }

  assert {
    condition = (
      scaleway_edge_services_cache_stage.this["this"].fallback_ttl == 60 &&
      scaleway_edge_services_cache_stage.this["this"].include_cookies
    )
    error_message = "Cache TTL and cookies sent"
  }
}

run "custom_domain" {
  command = plan

  variables {
    dns = { fqdns = ["cdn.example.com"] }
  }

  assert {
    condition     = scaleway_edge_services_dns_stage.this.fqdns == tolist(["cdn.example.com"]) && !scaleway_edge_services_dns_stage.this.wildcard_domain
    error_message = "Custom domain sent"
  }
}

run "wildcard_with_custom_certificate" {
  command = plan

  variables {
    dns       = { fqdns = ["example.com"], wildcard_domain = true }
    tls       = { managed_certificate = false, secret_ids = ["fr-par/11111111-2222-3333-4444-555555555555"] }
    plan_name = "professional"
  }

  assert {
    condition     = scaleway_edge_services_dns_stage.this.wildcard_domain
    error_message = "Wildcard domain accepted with a custom certificate on professional"
  }
}

run "plan_project_description" {
  command = apply

  variables {
    plan_name   = "starter"
    project_id  = "11111111-2222-3333-4444-555555555555"
    description = "front"
  }

  assert {
    condition = (
      scaleway_edge_services_plan.this["this"].name == "starter" &&
      scaleway_edge_services_plan.this["this"].project_id == "11111111-2222-3333-4444-555555555555" &&
      scaleway_edge_services_pipeline.this.description == "front" &&
      scaleway_edge_services_pipeline.this.project_id == "11111111-2222-3333-4444-555555555555" &&
      output.plan_name == "starter" &&
      output.project_id == "11111111-2222-3333-4444-555555555555"
    )
    error_message = "Plan, project and description passthrough"
  }
}

# ------------------------------------------------------------------------------
# Outputs
# ------------------------------------------------------------------------------

run "outputs_default_endpoint" {
  command = apply

  assert {
    condition = (
      output.endpoint_url == "https://abc123.pipeline.edge.scw.cloud" &&
      output.default_fqdn == "abc123.pipeline.edge.scw.cloud" &&
      output.pipeline_id == "aaaaaaaa-0000-0000-0000-000000000001" &&
      output.pipeline_status == "ready" &&
      output.backend_stage_id == "aaaaaaaa-0000-0000-0000-00000000000b" &&
      output.dns_stage_id == "aaaaaaaa-0000-0000-0000-00000000000d" &&
      output.certificate_expires_at == "2027-01-01T00:00:00Z" &&
      output.plan_name == null
    )
    error_message = "Default endpoint outputs"
  }
}

run "outputs_default_fqdn_derived_for_custom_domain" {
  command = apply

  variables {
    dns = { fqdns = ["cdn.example.com"] }
  }

  # The API leaves default_fqdn empty on a DNS stage with custom domains.
  override_resource {
    target = scaleway_edge_services_dns_stage.this
    values = { default_fqdn = "" }
  }

  assert {
    condition     = output.default_fqdn == "aaaaaaaa-0000-0000-0000-000000000001.svc.edge.scw.cloud"
    error_message = "default_fqdn is derived from the pipeline id when the API leaves it empty"
  }
}

run "outputs_custom_domain_https" {
  command = apply

  variables {
    dns = { fqdns = ["cdn.example.com"] }
  }

  assert {
    condition     = output.endpoint_url == "https://cdn.example.com"
    error_message = "Custom domain endpoint is https"
  }
}

run "outputs_custom_domain_without_tls_http" {
  command = apply

  variables {
    dns = { fqdns = ["cdn.example.com"] }
    tls = null
  }

  assert {
    condition     = output.endpoint_url == "http://cdn.example.com"
    error_message = "Custom domain without TLS is http"
  }

  expect_failures = [check.tls_disabled]
}

# ------------------------------------------------------------------------------
# Validations and preconditions
# ------------------------------------------------------------------------------

run "rejects_project_id" {
  command = plan

  variables {
    project_id = "not-a-uuid"
  }

  expect_failures = [var.project_id]
}

run "rejects_name_digit" {
  command = plan

  variables {
    name = "1edge"
  }

  expect_failures = [var.name]
}

run "rejects_name_underscore" {
  command = plan

  variables {
    name = "my_edge"
  }

  expect_failures = [var.name]
}

run "rejects_origin_none" {
  command = plan

  variables {
    origin = {}
  }

  expect_failures = [var.origin]
}

run "rejects_origin_both" {
  command = plan

  variables {
    origin = {
      s3 = { bucket_name = "assets", bucket_region = "fr-par" }
      lb = { lb_id = "fr-par-1/11111111-2222-3333-4444-555555555555", frontend_id = "fr-par-1/66666666-7777-8888-9999-000000000000", is_ssl = true }
    }
  }

  expect_failures = [var.origin]
}

run "rejects_bucket_region" {
  command = plan

  variables {
    origin = { s3 = { bucket_name = "assets", bucket_region = "us-east-1" } }
  }

  expect_failures = [var.origin]
}

run "rejects_bucket_name" {
  command = plan

  variables {
    origin = { s3 = { bucket_name = "My_Bucket", bucket_region = "fr-par" } }
  }

  expect_failures = [var.origin]
}

run "rejects_lb_id_not_zonal" {
  command = plan

  variables {
    origin = { lb = { lb_id = "11111111-2222-3333-4444-555555555555", frontend_id = "fr-par-1/66666666-7777-8888-9999-000000000000", is_ssl = true } }
  }

  expect_failures = [var.origin]
}

run "rejects_ttl_zero" {
  command = plan

  variables {
    cache = { ttl = 0 }
  }

  expect_failures = [var.cache]
}

run "rejects_ttl_fraction" {
  command = plan

  variables {
    cache = { ttl = 1.5 }
  }

  expect_failures = [var.cache]
}

run "rejects_secret_pem" {
  command = plan

  variables {
    tls = { managed_certificate = false, secret_ids = ["-----BEGIN CERTIFICATE-----"] }
  }

  expect_failures = [var.tls]
}

run "rejects_fqdn_invalid" {
  command = plan

  variables {
    dns = { fqdns = ["Not_A_Domain"] }
  }

  expect_failures = [var.dns]
}

run "rejects_fqdn_duplicate" {
  command = plan

  variables {
    dns = { fqdns = ["a.example.com", "a.example.com"] }
  }

  expect_failures = [var.dns]
}

run "rejects_waf_mode" {
  command = plan

  variables {
    waf = { mode = "block" }
  }

  expect_failures = [var.waf]
}

run "rejects_paranoia_level" {
  command = plan

  variables {
    waf = { paranoia_level = 5 }
  }

  expect_failures = [var.waf]
}

run "rejects_exclusion_duplicate" {
  command = plan

  variables {
    waf = { exclusion_rule_ids = [942100, 942100] }
  }

  expect_failures = [var.waf]
}

run "rejects_exclusion_zero" {
  command = plan

  variables {
    waf = { exclusion_rule_ids = [0] }
  }

  expect_failures = [var.waf]
}

run "rejects_plan_name" {
  command = plan

  variables {
    plan_name = "free"
  }

  expect_failures = [var.plan_name]
}

run "rejects_managed_with_secrets" {
  command = plan

  variables {
    tls = { managed_certificate = true, secret_ids = ["fr-par/11111111-2222-3333-4444-555555555555"] }
  }

  expect_failures = [scaleway_edge_services_tls_stage.this]
}

run "rejects_neither_managed_nor_secrets" {
  command = plan

  variables {
    tls = { managed_certificate = false }
  }

  expect_failures = [scaleway_edge_services_tls_stage.this]
}

run "rejects_wildcard_without_fqdn" {
  command = plan

  variables {
    dns = { wildcard_domain = true }
  }

  expect_failures = [scaleway_edge_services_dns_stage.this]
}

run "rejects_wildcard_with_managed_certificate" {
  command = plan

  variables {
    dns = { fqdns = ["example.com"], wildcard_domain = true }
  }

  expect_failures = [scaleway_edge_services_dns_stage.this]
}

run "rejects_wildcard_on_starter" {
  command = plan

  variables {
    dns       = { fqdns = ["example.com"], wildcard_domain = true }
    tls       = { managed_certificate = false, secret_ids = ["fr-par/11111111-2222-3333-4444-555555555555"] }
    plan_name = "starter"
  }

  expect_failures = [scaleway_edge_services_dns_stage.this]
}

# ------------------------------------------------------------------------------
# Checks
# ------------------------------------------------------------------------------

run "check_tls_disabled_warns" {
  command = plan

  variables {
    dns = { fqdns = ["cdn.example.com"] }
    tls = null
  }

  expect_failures = [check.tls_disabled]
}

run "check_waf_removed_warns" {
  command = plan

  variables {
    waf = null
  }

  expect_failures = [check.waf_not_enforcing]
}

run "check_waf_log_only_warns" {
  command = plan

  variables {
    waf = { mode = "log_only" }
  }

  expect_failures = [check.waf_not_enforcing]
}

run "check_origin_plaintext_warns" {
  command = plan

  variables {
    origin = { lb = { lb_id = "fr-par-1/11111111-2222-3333-4444-555555555555", frontend_id = "fr-par-1/66666666-7777-8888-9999-000000000000", is_ssl = false } }
  }

  expect_failures = [check.origin_plaintext]
}

# A clean configuration raises none of the checks: any warning would fail the run.
run "checks_silent_on_secure_configuration" {
  command = plan

  variables {
    origin = { lb = { lb_id = "fr-par-1/11111111-2222-3333-4444-555555555555", frontend_id = "fr-par-1/66666666-7777-8888-9999-000000000000", is_ssl = true } }
    dns    = { fqdns = ["cdn.example.com"] }
  }
}
