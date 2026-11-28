# stages Specification

## Purpose
The origin (Object Storage bucket or Load Balancer) with its validations, lock-down guidance and plain-HTTP warning, and the cache, TLS (managed or custom certificate), DNS (custom domains, wildcard) and WAF stages with their validations and checks.

## Requirements

### Requirement: Origin, exactly one backend
`origin` SHALL hold exactly one of `s3` (`bucket_name`, `bucket_region`, `is_website`, default `false`) or `lb` (`lb_id`, `frontend_id`, `is_ssl`, `domain_name`, `has_websocket`, default `false`) and the module SHALL create one `scaleway_edge_services_backend_stage.this` from it. `is_ssl` has no default: it must match the frontend.

#### Scenario: S3 origin
- **WHEN** `origin = { s3 = { bucket_name = "assets", bucket_region = "fr-par" } }`
- **THEN** a backend stage with that bucket and `is_website = false` is planned

#### Scenario: Load Balancer origin
- **WHEN** `origin = { lb = { lb_id = "fr-par-1/<uuid>", frontend_id = "fr-par-1/<uuid>", is_ssl = true } }`
- **THEN** a backend stage with that Load Balancer is planned

#### Scenario: Both or none
- **WHEN** `origin` sets both `s3` and `lb`, or neither
- **THEN** the plan is rejected with "origin must set exactly one of s3 or lb."

### Requirement: Origin value validation
`bucket_region` SHALL be `fr-par`, `nl-ams` or `pl-waw`; `bucket_name` SHALL be 3 to 63 characters of lowercase letters, digits, dots and hyphens; `lb_id` and `frontend_id` SHALL be zonal ids (`<zone>/<uuid>`, as `scaleway_lb.id` and `scaleway_lb_frontend.id` give).

#### Scenario: Unsupported bucket region
- **WHEN** `origin.s3.bucket_region = "us-east-1"`
- **THEN** the plan is rejected with "bucket_region must be fr-par, nl-ams or pl-waw."

#### Scenario: Invalid bucket name
- **WHEN** `origin.s3.bucket_name = "My_Bucket"`
- **THEN** the plan is rejected with "bucket_name must be 3-63 characters: lowercase letters, digits, dots and hyphens."

#### Scenario: Non-zonal Load Balancer id
- **WHEN** `origin.lb.lb_id` is a bare UUID
- **THEN** the plan is rejected with "lb_id and frontend_id must be zonal ids such as fr-par-1/<uuid> (the id of scaleway_lb and scaleway_lb_frontend)."

### Requirement: Origin type change is a replacement
Changing the origin between `s3` and `lb` SHALL replace the backend stage (provider `fix(edge_services): force replacement of backend stage on backend type change`, 2.87.0); changing the bucket or the Load Balancer within one type updates the stage in place. The README SHALL state it.

#### Scenario: Switch origin type
- **WHEN** an applied `s3` origin is replaced by an `lb` origin
- **THEN** the plan shows the backend stage replaced and the chain re-pointed to the new stage

### Requirement: Plain-HTTP Load Balancer origin warning
The module SHALL raise the check warning `origin_plaintext` when `origin.lb.is_ssl = false`. The warning text SHALL say that traffic between the edge and the Load Balancer is unencrypted and that the frontend must also be locked down with an ACL matching `ips_edge_services` (the `scaleway-lb` module adds `match.ips_edge_services`), so the Load Balancer cannot be reached around the CDN and the WAF.

#### Scenario: Plain origin
- **WHEN** `origin.lb.is_ssl = false`
- **THEN** the plan warns that the origin connection is not encrypted and names the `ips_edge_services` lock-down

#### Scenario: TLS origin
- **WHEN** `origin.lb.is_ssl = true` or the origin is S3
- **THEN** no warning is raised

### Requirement: Origin lock-down is documented
The `origin` input description, the README and `SECURITY.md` SHALL state that Edge Services protects nothing if the origin stays directly reachable, and that a Load Balancer origin needs an ACL on its frontend matching `ips_edge_services` (the `scaleway-lb` module adds `match.ips_edge_services`). The module neither creates nor changes the bucket or the Load Balancer.

#### Scenario: Load Balancer origin
- **WHEN** the README is read
- **THEN** it contains the `ips_edge_services` ACL guidance

### Requirement: Object Storage origin limitation is documented
The README and `SECURITY.md` SHALL state the limitation found in the real test (2026-11-28): Edge Services could only read objects that are public-read (a private object behind the bucket website feature returned `AccessDenied`) and no bucket-policy principal for Edge Services is documented, so the bucket must hold only content meant to be public, the bucket endpoint bypasses the CDN and the WAF, and the README SHALL NOT recommend making a bucket public.

#### Scenario: Reader of the README
- **WHEN** the README is read
- **THEN** it states the limitation honestly and does not suggest a public bucket

### Requirement: Cache stage
The module SHALL create `scaleway_edge_services_cache_stage.this` unless `cache = null`, with `fallback_ttl = cache.ttl` (default `3600` seconds, the provider default; a whole number of at least 1) and `include_cookies = cache.include_cookies` (default `false`).

#### Scenario: Default cache
- **WHEN** `cache` is not set
- **THEN** a cache stage with a TTL of 3600 seconds and no cookie caching is planned

#### Scenario: Cache disabled
- **WHEN** `cache = null`
- **THEN** no cache stage is planned

#### Scenario: Invalid TTL
- **WHEN** `cache.ttl = 0` or `cache.ttl = 1.5`
- **THEN** the plan is rejected with "cache.ttl must be a whole number of seconds, at least 1."

### Requirement: TLS stage, managed certificate by default
The module SHALL create `scaleway_edge_services_tls_stage.this` unless `tls = null`. By default (`tls.managed_certificate = true`) Scaleway generates and renews a Let's Encrypt certificate. A custom certificate SHALL be given as `tls.secret_ids` (Secret Manager secret ids of a certificate, `<region>/<uuid>`) with `tls.managed_certificate = false`; the module never accepts or stores a PEM.

#### Scenario: Managed certificate
- **WHEN** `tls` is not set
- **THEN** a TLS stage with `managed_certificate = true` and no secrets is planned

#### Scenario: Custom certificate
- **WHEN** `tls = { managed_certificate = false, secret_ids = ["fr-par/<uuid>"] }`
- **THEN** a TLS stage with that secret and `managed_certificate = false` is planned

#### Scenario: Both managed and custom
- **WHEN** `tls = { managed_certificate = true, secret_ids = ["fr-par/<uuid>"] }`
- **THEN** the plan is rejected with "tls.managed_certificate = true cannot be combined with tls.secret_ids: set managed_certificate = false to use a custom certificate."

#### Scenario: Neither managed nor custom
- **WHEN** `tls = { managed_certificate = false }`
- **THEN** the plan is rejected with "A TLS stage needs a managed certificate or at least one secret in tls.secret_ids."

#### Scenario: Malformed secret id
- **WHEN** `tls.secret_ids = ["-----BEGIN CERTIFICATE-----"]`
- **THEN** the plan is rejected with "tls.secret_ids must be Secret Manager secret ids such as fr-par/<uuid>; never pass a certificate."

### Requirement: Plain-HTTP custom domain warning
The module SHALL raise the check warning `tls_disabled` when `tls = null` and `dns.fqdns` is not empty, because the custom domains are then served over plain HTTP only.

#### Scenario: Custom domain without TLS
- **WHEN** `tls = null` and `dns.fqdns = ["cdn.example.com"]`
- **THEN** the plan warns that the custom domain is served without TLS

#### Scenario: TLS present
- **WHEN** `tls` is set, or `dns.fqdns` is empty
- **THEN** no warning is raised

### Requirement: DNS stage and custom domains
The module SHALL always create `scaleway_edge_services_dns_stage.this`. `dns.fqdns` SHALL be a list of unique lowercase fully qualified domain names (default empty: the default endpoint `default_fqdn` only). The module creates no DNS record: the caller points a CNAME at `default_fqdn`.

#### Scenario: Default endpoint
- **WHEN** `dns` is not set
- **THEN** a DNS stage without FQDNs is planned and `default_fqdn` is exposed

#### Scenario: Custom domain
- **WHEN** `dns.fqdns = ["cdn.example.com"]`
- **THEN** the DNS stage carries that FQDN and `endpoint_url` is `https://cdn.example.com`

#### Scenario: Invalid FQDN
- **WHEN** `dns.fqdns = ["Not_A_Domain"]` or contains a duplicate
- **THEN** the plan is rejected with "dns.fqdns must be unique, lowercase fully qualified domain names such as cdn.example.com."

### Requirement: Wildcard domain
`dns.wildcard_domain` SHALL be a boolean (default `false`) that requires at least one FQDN and a custom certificate: a wildcard cannot be served by a managed Let's Encrypt certificate (provider description: "A wildcard certificate is required").

#### Scenario: Wildcard without domain
- **WHEN** `dns.wildcard_domain = true` and `dns.fqdns` is empty
- **THEN** the plan is rejected with "dns.wildcard_domain needs at least one entry in dns.fqdns."

#### Scenario: Wildcard with managed certificate
- **WHEN** `dns.wildcard_domain = true` and `tls.managed_certificate = true` (or `tls = null`)
- **THEN** the plan is rejected with "dns.wildcard_domain needs a custom certificate: set tls = { managed_certificate = false, secret_ids = [...] }."

### Requirement: WAF stage, on by default
The module SHALL create `scaleway_edge_services_waf_stage.this` unless `waf = null`, with `mode` (`log_only`, `enable` or `disable`; default `enable`), `paranoia_level` (1 to 4; default `1`) and `exclusion_rule_ids` (OWASP CRS rule ids, unique whole numbers of at least 1, default empty, sent in ascending order). The module SHALL raise the check warning `waf_not_enforcing` when `waf = null` or `waf.mode` is not `enable`.

#### Scenario: Default WAF
- **WHEN** `waf` is not set
- **THEN** a WAF stage with mode `enable` and paranoia level 1 is planned and no warning is raised

#### Scenario: Log-only tuning
- **WHEN** `waf = { mode = "log_only", paranoia_level = 2 }`
- **THEN** the stage is planned with those values and the plan warns that the WAF does not block requests

#### Scenario: WAF removed
- **WHEN** `waf = null`
- **THEN** no WAF stage is planned and the plan warns that the pipeline has no WAF

#### Scenario: Invalid mode
- **WHEN** `waf.mode = "block"`
- **THEN** the plan is rejected with "waf.mode must be log_only, enable or disable."

#### Scenario: Invalid paranoia level
- **WHEN** `waf.paranoia_level = 5`
- **THEN** the plan is rejected with "waf.paranoia_level must be a whole number from 1 to 4."

#### Scenario: Invalid exclusion rules
- **WHEN** `waf.exclusion_rule_ids = [942100, 942100]` or `[0]`
- **THEN** the plan is rejected with "waf.exclusion_rule_ids must be unique whole numbers of at least 1 (OWASP CRS rule ids)."

#### Scenario: Unsorted exclusion rules
- **WHEN** `waf.exclusion_rule_ids = [942100, 920350]`
- **THEN** the stage receives `[920350, 942100]`
