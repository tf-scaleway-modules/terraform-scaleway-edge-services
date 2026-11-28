<p align="center">
  <img src="https://raw.githubusercontent.com/tf-scaleway-modules/.github/main/profile/assets/modules/tf-scaleway-edge-services-logo.png" alt="TF Scaleway Edge Services" width="600">
</p>

# Scaleway Edge Services Terraform Module

[![License: Apache 2.0][apache-shield]][apache]
[![OpenTofu | Terraform >= 1.11][terraform-badge]][terraform-url]
[![Scaleway provider ~> 2.93][scaleway-badge]][scaleway-url]
[![Latest release][release-badge]][release-url]

A Terraform/OpenTofu module for Scaleway Edge Services (CDN, TLS, WAF) in front of one origin, an Object Storage bucket or a Load Balancer: a pipeline with its chained stages, secure by default (WAF blocking at paranoia level 1, managed TLS certificate, no secret in the state), and an optional, explicit project-level subscription plan.

## Features

- **Secure defaults**: WAF in mode `enable` (paranoia level 1) and a TLS stage with a managed Let's Encrypt certificate; both can be removed with `null`, and plan-time checks warn (`waf_not_enforcing`, `tls_disabled`, `origin_plaintext`)
- **Pipeline that serves traffic**: the module creates the DNS stage and the head stage the API needs (a pipeline without a head stage serves nothing)
- **Computed stage chain**: `dns -> tls -> cache -> waf -> backend`, each stage points at the next one that exists
- **No secret**: a custom certificate is a Secret Manager secret id, never a PEM
- **Explicit plan**: the project subscription (`plan_name`) is never managed unless you set it

## Quick Start

### Prerequisites

- OpenTofu >= 1.11.0 or Terraform >= 1.11.0
- A Scaleway account with API credentials for the `scaleway/scaleway` provider (`~> 2.93`; WAF `exclusion_rules` need 2.86.0, the safe origin type change 2.87.0)
- An Edge Services subscription on the project (Starter is enough), or `plan_name` below

### Object Storage origin on the default endpoint

```hcl
module "edge" {
  source = "git::https://github.com/tf-scaleway-modules/terraform-scaleway-edge-services.git?ref=v1.0.0"

  name   = "my-edge"
  origin = { s3 = { bucket_name = "my-assets", bucket_region = "fr-par" } }
}
```

Read [Lock the origin down](#lock-the-origin-down) first: Edge Services can only read public-read objects of a bucket (private content did not work in the real test), so the bucket must hold only content meant to be public.

### Custom domain

```hcl
module "edge" {
  source = "git::https://github.com/tf-scaleway-modules/terraform-scaleway-edge-services.git?ref=v1.0.0"

  name   = "my-edge"
  origin = { s3 = { bucket_name = "my-assets", bucket_region = "fr-par" } }
  dns    = { fqdns = ["cdn.example.com"] }
}

# The module creates no DNS record: point a CNAME at the default endpoint.
resource "scaleway_domain_record" "cdn" {
  dns_zone = "example.com"
  name     = "cdn"
  type     = "CNAME"
  data     = "${module.edge.default_fqdn}."
}
```

The pipeline serves HTTPS on the default endpoint `https://<pipeline id>.svc.edge.scw.cloud` (output `default_fqdn`) as soon as its name resolves, and the custom domain is recognised through the CNAME (plain HTTP redirects to HTTPS on the host).

> **Known issue (v1.0.0)**: the managed Let's Encrypt certificate of a custom domain was **not issued** in the real tests (the pipeline kept reporting `dns_cname_dont_exist` although the CNAME resolves, and `certificate_expires_at` stayed `null`, 40 minutes of observation), so HTTPS on the custom domain is **not verified**. Check `certificate_expires_at` and the pipeline status before relying on a custom domain; the default endpoint is verified.

For a custom certificate set `tls = { managed_certificate = false, secret_ids = ["fr-par/<secret uuid>"] }`: the secret is a certificate stored in Secret Manager in the provider's region; wildcard domains (`dns.wildcard_domain`) need one.

### Stage chain

```
client -> dns -> tls -> cache -> waf -> backend (bucket or Load Balancer)
```

Every stage but the DNS stage and the backend can be removed with `null` (`tls`, `cache`, `waf`). The DNS stage cannot point at a WAF stage, so a WAF needs a TLS or a cache stage in front of it. The WAF sits behind the cache: cached responses are not inspected again. Tags do not exist on Edge Services resources.

### Lock the origin down

Edge Services protects nothing if the origin stays directly reachable.

- **Load Balancer origin**: add an ACL on the frontend matching `ips_edge_services` (the `scaleway-lb` module adds `match.ips_edge_services`); use `is_ssl = true` (the `origin_plaintext` check warns otherwise).
- **Bucket origin (limitation)**: in the real test Edge Services could only read objects that are **public-read**; a private object returned `AccessDenied`, also behind the bucket website feature, and Scaleway documents no bucket-policy principal for Edge Services. So the bucket must hold only content meant to be public (keep everything else in another bucket), the bucket itself stays private (no listing), and the bucket's own endpoint bypasses the CDN and the WAF. The module creates and changes neither the bucket nor the Load Balancer.

### Subscription plan (`plan_name`)

`plan_name` is `null` by default: the module does not touch the subscription. The plan is **project-wide** and billed monthly (prorated daily):

| Action | Effect |
|--------|--------|
| set `plan_name` | selects the plan and **overwrites an existing subscription** (an existing plan cannot be detected at plan time) |
| change `plan_name` | re-selects the plan in place (an upgrade or a downgrade) |
| set it back to `null`, or destroy the module | **unsubscribes the whole project**, including pipelines of other modules |

Only one module instance per project may set it. To manage a subscription that already exists, import it before the first apply: `import { to = module.edge.scaleway_edge_services_plan.this["this"] id = "<project_id>/<plan_name>" }`. The Starter plan includes one pipeline and no wildcard domain.

### Destructive edits

| Change | Result |
|--------|--------|
| `project_id` | **replaces every resource** (all are `ForceNew` on the project) |
| `origin` from `s3` to `lb` (or back) | replaces the backend stage; stages pointing at it are updated |
| `plan_name` to `null`, or destroy | unsubscribes the whole project |
| destroy with `plan_name` set | the plan can only be removed once the server has finished deleting the pipeline: the destroy may fail once with `Can't delete plan while there is active pipeline`; **run the destroy again** (a few seconds later it succeeds) |
| `waf = null`, `tls = null`, `cache = null` | removes the stage and re-points its neighbours (the first plan after may show one extra in-place update on a neighbour) |

### DNS stays yours

The module never creates or removes DNS records. Destroying it releases `default_fqdn` while your CNAME keeps pointing at it: **remove your records in the same change**, a dangling CNAME to a released name is a subdomain-takeover risk. The same goes for any TLS validation record you created.

### What lands in state

Pipeline and stage ids and pointers, origin configuration, FQDNs and `default_fqdn`, TLS secret ids (references, not secret material), `certificate_expires_at`, WAF mode, paranoia level and exclusion rules, cache TTL and the plan name. **No secret**: no input or output is sensitive. See [SECURITY.md](SECURITY.md).

### Input reference

| Input | Notes |
|-------|-------|
| `name`, `origin` | Required. `origin` is exactly one of `s3` (`bucket_name`, `bucket_region` in fr-par/nl-ams/pl-waw, `is_website`) or `lb` (zonal `lb_id` and `frontend_id`, `is_ssl`, `domain_name`, `has_websocket`) |
| `waf` | `{ mode = "enable", paranoia_level = 1, exclusion_rule_ids = [] }`; `null` removes the stage |
| `cache` | `{ ttl = 3600, include_cookies = false }`; `null` removes the stage |
| `tls` | `{ managed_certificate = true, secret_ids = [] }`; `null` removes the stage (plain HTTP) |
| `dns` | `{ fqdns = [], wildcard_domain = false }`; empty `fqdns` serves the default endpoint only |
| `plan_name` | `starter`, `professional`, `advanced` or `null` |
| `project_id`, `description` | Project (`null` uses the provider default) and pipeline description |

Outputs: `project_id`, `pipeline_id`, `pipeline_status`, `backend_stage_id`, `waf_stage_id`, `cache_stage_id`, `tls_stage_id`, `dns_stage_id`, `default_fqdn` (the CNAME target), `fqdns`, `endpoint_url`, `certificate_expires_at`, `plan_name`.

Not in 1.0.0: route stage and several origins, Serverless Container and Function origins, cache purge requests, data sources.

## Examples

- [Minimal](./examples/minimal/) - pipeline in front of an existing bucket, default endpoint
- [Complete](./examples/complete/) - private bucket with one public object, WAF exclusion rules, custom domain with its CNAME, optional plan

## Compatibility

Records what was applied against a real account before each release (see [TESTING.md](TESTING.md)).

| Module | OpenTofu | Terraform | Provider | Examples applied |
|--------|----------|-----------|----------|------------------|
| 1.0.0 | 1.13.10 (validate, unit tests, integration, example); Terraform 1.17.2 validates the module and examples | 1.17.2 (validate only) | 2.93.0 | Applied 2026-11-28 in fr-par: integration fixture `owner` (Starter plan, private bucket with one public-read object, WAF `enable` PL1 with exclusion rules, cache, managed TLS stage, custom domain with its CNAME under `tfmod-it.leminnov.net`: HTTPS on the default endpoint returns the object, the WAF blocks an XSS probe, empty second plan, destroyed, plan back to `unknown_name`, no leftover) and `examples/complete` (same stages, empty second plan, destroyed). **Not verified**: managed certificate of a custom domain (never issued, see the known issue), custom certificate from Secret Manager, Load Balancer origin, `professional`/`advanced` plans, wildcard domains, `least` mode |

CI validates the module and every example on OpenTofu and Terraform and runs the unit suite on OpenTofu. The Load Balancer origin is covered by the unit suite only.

## Testing

See [TESTING.md](TESTING.md): `mise run test` (unit), `mise run test-integration` (real account).

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.11.0 |
| <a name="requirement_scaleway"></a> [scaleway](#requirement\_scaleway) | ~> 2.93 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_scaleway"></a> [scaleway](#provider\_scaleway) | ~> 2.93 |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [scaleway_edge_services_backend_stage.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/edge_services_backend_stage) | resource |
| [scaleway_edge_services_cache_stage.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/edge_services_cache_stage) | resource |
| [scaleway_edge_services_dns_stage.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/edge_services_dns_stage) | resource |
| [scaleway_edge_services_head_stage.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/edge_services_head_stage) | resource |
| [scaleway_edge_services_pipeline.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/edge_services_pipeline) | resource |
| [scaleway_edge_services_plan.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/edge_services_plan) | resource |
| [scaleway_edge_services_tls_stage.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/edge_services_tls_stage) | resource |
| [scaleway_edge_services_waf_stage.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/edge_services_waf_stage) | resource |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_cache"></a> [cache](#input\_cache) | Cache stage: `ttl` (seconds, whole number of at least 1; the provider default 3600) and `include_cookies` (store responses to requests with cookies). `null` removes the stage. | <pre>object({<br/>    ttl             = optional(number, 3600)<br/>    include_cookies = optional(bool, false)<br/>  })</pre> | `{}` | no |
| <a name="input_description"></a> [description](#input\_description) | Description of the pipeline. `null` sets none. | `string` | `null` | no |
| <a name="input_dns"></a> [dns](#input\_dns) | DNS stage (always present, it is the head of the pipeline): `fqdns` are custom domains (unique, lowercase), empty serves the<br/>default endpoint (`default_fqdn` output) only. The module creates no DNS record: point a CNAME of each domain at<br/>`default_fqdn` yourself, and remove it yourself when the module is destroyed (a dangling CNAME is a subdomain-takeover risk).<br/>`wildcard_domain` serves the subdomains too; it needs a custom certificate and a plan other than starter. | <pre>object({<br/>    fqdns           = optional(list(string), [])<br/>    wildcard_domain = optional(bool, false)<br/>  })</pre> | `{}` | no |
| <a name="input_name"></a> [name](#input\_name) | Name of the pipeline. Must start with a letter, contain only letters, numbers and hyphens, and be 1 to 63 characters long. | `string` | n/a | yes |
| <a name="input_origin"></a> [origin](#input\_origin) | The origin the pipeline serves: exactly one of `s3` (an Object Storage bucket: `bucket_name`, `bucket_region`, `is_website`)<br/>or `lb` (a Load Balancer frontend: `lb_id` and `frontend_id` as zonal ids such as `fr-par-1/<uuid>`, `is_ssl` which must match<br/>the frontend, optional `domain_name` sent as Host header and `has_websocket`). Changing from `s3` to `lb` (or back) REPLACES the<br/>backend stage. Lock the origin down: Edge Services protects nothing if the origin stays directly reachable. A Load Balancer<br/>frontend needs an ACL matching `ips_edge_services` (the scaleway-lb module adds `match.ips_edge_services`). For a bucket,<br/>Edge Services could only read public-read objects (private content through the bucket website did NOT work in the 2026-11-28<br/>test), so the bucket holds only content meant to be public, and the bucket endpoint bypasses the CDN and the WAF. The module<br/>creates and changes neither the bucket nor the Load Balancer. | <pre>object({<br/>    s3 = optional(object({<br/>      bucket_name   = string<br/>      bucket_region = string<br/>      is_website    = optional(bool, false)<br/>    }))<br/>    lb = optional(object({<br/>      lb_id         = string<br/>      frontend_id   = string<br/>      is_ssl        = bool<br/>      domain_name   = optional(string)<br/>      has_websocket = optional(bool, false)<br/>    }))<br/>  })</pre> | n/a | yes |
| <a name="input_plan_name"></a> [plan\_name](#input\_plan\_name) | Edge Services subscription plan of the PROJECT (`starter`, `professional` or `advanced`), billed monthly. `null` (default)<br/>manages no plan. Setting it selects the plan and overwrites an existing subscription (import it first with<br/>`import { id = "<project_id>/<plan_name>" }` to manage it); changing it re-selects the plan (an upgrade or a downgrade);<br/>setting it back to `null` or destroying the module UNSUBSCRIBES THE WHOLE PROJECT, including pipelines of other modules.<br/>Only one module instance per project may set it. | `string` | `null` | no |
| <a name="input_project_id"></a> [project\_id](#input\_project\_id) | Scaleway Project ID (UUID) in which the pipeline and its stages are created. `null` uses the default project of the provider configuration; the project actually used is exposed by the `project_id` output. Changing it REPLACES every resource of the module. | `string` | `null` | no |
| <a name="input_tls"></a> [tls](#input\_tls) | TLS stage. By default Scaleway generates and renews a Let's Encrypt certificate (`managed_certificate = true`). For a custom<br/>certificate set `managed_certificate = false` and `secret_ids` to Secret Manager secret ids of a certificate<br/>(`<region>/<uuid>`, the region is the one of the provider); the module never takes a PEM. `null` removes the stage:<br/>custom domains are then served over plain HTTP (the `tls_disabled` check warns). | <pre>object({<br/>    managed_certificate = optional(bool, true)<br/>    secret_ids          = optional(list(string), [])<br/>  })</pre> | `{}` | no |
| <a name="input_waf"></a> [waf](#input\_waf) | Web Application Firewall stage: `mode` (`enable` blocks, `log_only` only logs, `disable`), `paranoia_level` (1 to 4; higher<br/>classes more requests as malicious and gives false positives) and `exclusion_rule_ids` (OWASP CRS rule ids to exclude).<br/>Enabled by default in mode `enable` at level 1 (secure default of the module, not the server default); `null` removes the<br/>stage (the `waf_not_enforcing` check warns). A WAF needs a TLS or a cache stage in front of it. The WAF sits behind the<br/>cache: cached responses are not inspected again. | <pre>object({<br/>    mode               = optional(string, "enable")<br/>    paranoia_level     = optional(number, 1)<br/>    exclusion_rule_ids = optional(list(number), [])<br/>  })</pre> | `{}` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_backend_stage_id"></a> [backend\_stage\_id](#output\_backend\_stage\_id) | The ID of the backend stage (the origin). |
| <a name="output_cache_stage_id"></a> [cache\_stage\_id](#output\_cache\_stage\_id) | The ID of the cache stage, or null when cache = null. |
| <a name="output_certificate_expires_at"></a> [certificate\_expires\_at](#output\_certificate\_expires\_at) | Expiration date of the TLS certificate, or null without a TLS stage (a managed certificate is issued after the CNAME of the custom domain resolves). |
| <a name="output_default_fqdn"></a> [default\_fqdn](#output\_default\_fqdn) | The default endpoint of the pipeline (<pipeline id>.svc.edge.scw.cloud unless the API reports another): the CNAME target of the custom domains in dns.fqdns. |
| <a name="output_dns_stage_id"></a> [dns\_stage\_id](#output\_dns\_stage\_id) | The ID of the DNS stage (the head of the pipeline). |
| <a name="output_endpoint_url"></a> [endpoint\_url](#output\_endpoint\_url) | URL of the pipeline: the first custom domain, else the default endpoint; https when a TLS stage exists, http otherwise. |
| <a name="output_fqdns"></a> [fqdns](#output\_fqdns) | The custom domains of the pipeline. |
| <a name="output_pipeline_id"></a> [pipeline\_id](#output\_pipeline\_id) | The ID of the pipeline. |
| <a name="output_pipeline_status"></a> [pipeline\_status](#output\_pipeline\_status) | The status of the pipeline. |
| <a name="output_plan_name"></a> [plan\_name](#output\_plan\_name) | The subscription plan managed by the module, or null when plan\_name is not set. |
| <a name="output_project_id"></a> [project\_id](#output\_project\_id) | The Project ID the pipeline was created in. |
| <a name="output_tls_stage_id"></a> [tls\_stage\_id](#output\_tls\_stage\_id) | The ID of the TLS stage, or null when tls = null. |
| <a name="output_waf_stage_id"></a> [waf\_stage\_id](#output\_waf\_stage\_id) | The ID of the WAF stage, or null when waf = null. |
<!-- END_TF_DOCS -->

## License

Licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE) for details.

Copyright 2026 - This module is independently maintained and not affiliated with Scaleway.

## Disclaimer

This module is provided "as is" without warranty of any kind. Always test in non-production environments first.

---

[apache-shield]: https://img.shields.io/badge/License-Apache%202.0-blue
[apache]: https://opensource.org/licenses/Apache-2.0
[terraform-badge]: https://img.shields.io/badge/OpenTofu%20%7C%20Terraform-%E2%89%A5%201.11-7B42BC
[terraform-url]: https://opentofu.org
[scaleway-badge]: https://img.shields.io/badge/Scaleway%20provider-~%3E%202.93-4F0599
[scaleway-url]: https://registry.terraform.io/providers/scaleway/scaleway/latest
[release-badge]: https://img.shields.io/github/v/release/tf-scaleway-modules/terraform-scaleway-edge-services?sort=semver&logo=github
[release-url]: https://github.com/tf-scaleway-modules/terraform-scaleway-edge-services/releases
