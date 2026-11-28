## Context

New module in the `scaleway-rdb` family (singletons named `this`, `variables.tf` as the whole input contract, preconditions on resources, `checks.tf` for warnings, mock-provider unit tests, two examples, a real-account fixture). Edge Services is a chain of stages in a pipeline; this module builds the chain for the common case (one origin, optional WAF, cache, TLS, custom domains) and hides the stage wiring.

## Goals / Non-Goals

**Goals:** a pipeline that serves traffic after one apply (head stage included), HTTPS with a managed certificate and a WAF in front by default, no secret in state, an explicit plan subscription, an empty second plan.

**Non-Goals (v1.0.0):** route stage and several origins; Serverless Container and Function origins; cache purge requests (an action run when `purge_requests` changes, not state: callers use `scw edge-services purge-request create`); data sources; creating DNS records (a CNAME in the caller's zone, and the zone is not the module's); several pipelines per module instance (call the module once per pipeline: the Starter plan allows one anyway).

## Decisions

### Resources and arguments (provider `scaleway/scaleway`, floor `~> 2.93`)

Verified against the provider source at v2.93.0 (`internal/services/edgeservices`). Introduction versions come from the first commit touching each argument (GitHub history) mapped to the first release published after it; where a commit and a release share a day the later release is given.

| Resource | Arguments used | Introduced |
|---|---|---|
| `scaleway_edge_services_pipeline.this` | `name`, `description`, `project_id`; read-only `status` | 2.52.0 (PR #2637, 2025-03-12) |
| `scaleway_edge_services_backend_stage.this` | `pipeline_id`, `s3_backend_config {bucket_name, bucket_region, is_website}`, `lb_backend_config { lb_config {id, frontend_id, is_ssl, domain_name, zone} }` | 2.52.0 |
| same | `lb_config.has_websocket` | 2.67.0 (PR #3605, 2026-01-15) |
| same | replacement on backend type change (`CustomizeDiff` `ForceNew`) | 2.87.0 (PR #4479, 2026-10-15) |
| `scaleway_edge_services_waf_stage.this` | `pipeline_id`, `backend_stage_id`, `paranoia_level`, `mode` | 2.53.0 (PR #2999, 2025-03-26) |
| same | `exclusion_rules { rule_id }` | 2.86.0 (PR #4440, 2026-10-06): **the argument that sets the floor** |
| `scaleway_edge_services_cache_stage.this` | `pipeline_id`, `backend_stage_id`, `fallback_ttl` | 2.52.0 |
| same | `waf_stage_id` | 2.53.0 (PR #3035, 2025-04-15) |
| same | `include_cookies` | 2.57.0 (PR #3184, 2025-06-27) |
| `scaleway_edge_services_tls_stage.this` | `pipeline_id`, `managed_certificate`, `secrets { secret_id }`, `backend_stage_id`, `cache_stage_id`; read-only `certificate_expires_at` | 2.52.0 |
| same | `waf_stage_id` | 2.53.0 |
| `scaleway_edge_services_dns_stage.this` | `pipeline_id`, `fqdns`, `tls_stage_id`, `cache_stage_id`, `backend_stage_id`; read-only `default_fqdn` | `fqdns` and links 2.52.0, `default_fqdn` 2.63.0 (PR #3459, 2025-11-12) |
| same | `wildcard_domain` | 2.78.0 (PR #4136, 2026-06-26; 2.77.1 was released the same day) |
| `scaleway_edge_services_head_stage.this` | `pipeline_id` (ForceNew), `head_stage_id` | 2.52.0 |
| `scaleway_edge_services_plan.this` | `name`, `project_id` | 2.52.0; canceled/updated plan read fix 2.84.0 (PR #4396, 2026-09-28) |

Floor decision: `~> 2.93`, the version the integration run is executed with and every argument above exists in it. The lowest version providing every argument is 2.86.0 (`exclusion_rules`); 2.87.0 adds the safe replacement on origin type change, which the module relies on (without it a type change fails server-side instead of replacing the stage), so anything lower would be unsafe to consume.

Provider facts that shape the module (source, not documentation):
- No Edge Services resource has `tags`, `region` or `zone` at the top level: the module has no `tags`, `region` or `zone` input; region and zone come from the provider, and the origin objects carry their own (`bucket_region`, zonal ids). Every resource's `project_id` is `ForceNew`.
- The pipeline alone serves nothing: the API reports `pipeline_missing_head_stage` until a stage is set as head (checked in the recorded cassette `edge-services-dns-basic`), hence the head stage resource and the always-present DNS stage (the head must be a DNS stage).
- Stages point at the **next** stage: `dns` has `backend_stage_id`/`cache_stage_id`/`tls_stage_id` (no WAF), `tls` has `backend`/`cache`/`waf`/`route`, `cache` has `backend`/`waf`/`route`, `waf` has `backend_stage_id`; each set is `ConflictsWith` of its siblings, so exactly one is sent.
- `head_stage` `Read` does nothing: drift on the head (removed out of band) is not detected by the provider. Destroy calls `RemoveHeadStage`.
- `scaleway_edge_services_plan` Create calls `SelectPlan` (overwrites), Update calls `SelectPlan` when `name` changes, Delete calls `DeleteCurrentPlan` (project-wide unsubscribe) and ignores a 404. Import id is `<project_id>/<plan_name>`.
- Live check (2026-11-28): `scw edge-services plan list` gives `starter` (1 pipeline, 100 GB, no wildcard), `professional`, `advanced`; the sandbox project has plan `unknown_name` (no subscription) and no pipeline. Public pricing: Starter 0.99 EUR/month, WAF from 4 EUR/month.

### Inputs (9)

`name` (required), `origin` (required), `project_id`, `description`, `cache`, `waf`, `tls`, `dns`, `plan_name`.

- One object per stage so a stage is configured, and removed with `null`, as a unit. Boolean attributes keep the provider's names (`is_ssl`, `has_websocket`, `include_cookies`, `wildcard_domain`, `managed_certificate`, `is_website`) because they mirror the resource arguments and live inside objects (the `enable_`/`is_` prefix rule targets top-level variables).
- `origin`: `s3 = { bucket_name, bucket_region, is_website = false }` or `lb = { lb_id, frontend_id, is_ssl, domain_name = null, has_websocket = false }`. `bucket_region` is **required**: the attribute is optional and not computed in the provider and the API returns the region, so omitting it would diff forever. LB ids are zonal (`fr-par-1/<uuid>`), the read-back form (also `DiffSuppressFunc` `dsf.Locality` in the provider); the zone is taken from them, which removes a `zone` input. `is_ssl` has no default because only the caller knows the frontend.
- `cache = { ttl = 3600, include_cookies = false }`: 3600 is the provider default (`fallback_ttl`), so no invented default.
- `waf = { mode = "enable", paranoia_level = 1, exclusion_rule_ids = [] }`, enabled by default.
- `tls = { managed_certificate = true, secret_ids = [] }`, enabled by default.
- `dns = { fqdns = [], wildcard_domain = false }`: the DNS stage always exists. `fqdns = []` is sent as `null` (the attribute is optional and computed: nothing sent, nothing diffs).
- `plan_name = null`: nothing subscribed.

### Defaults that differ from the server (DEVIATION list)

- `DEVIATION(terraform-variables)` on `waf`: `mode = "enable"` and `paranoia_level = 1` are module decisions, not what the server applies when the argument is omitted (the provider requires `paranoia_level` and leaves `mode` to the server). Secure by default is the point of the module; `terraform-variables` asks for `null` when a default differs from the server. Paranoia level 1 is the least false-positive-prone level of the OWASP Core Rule Set, `enable` blocks; `mode = "log_only"` is the tuning escape hatch, flagged by the `waf_not_enforcing` check.
- `DEVIATION(terraform-variables)` on `tls`: the TLS stage with a managed certificate exists by default (the server has no TLS stage unless one is created).
- `DEVIATION(terraform-security)` plan overwrite: the module cannot refuse to overwrite or downgrade an existing project subscription at plan time (no data source for the current plan exists in provider 2.93.0, `ls internal/services/edgeservices/*data_source.go`). Mitigation: `plan_name = null` by default, the import path in the README, the `plan_name` description, and the integration fixture refusing to run when the project already has a plan or a pipeline.

### Validations (variable-level, each with a scenario in the specs)

`project_id` UUID; `name` pattern; `origin` exactly one of `s3`/`lb`, `bucket_region` in `fr-par`/`nl-ams`/`pl-waw` (the Object Storage regions), `bucket_name` pattern, LB ids zonal; `cache.ttl` whole number >= 1; `tls.secret_ids` regional secret-id pattern `^[a-z]{2}-[a-z]{3}/<uuid>$` (the form the provider reads back, `regional.NewIDString`: the secrets list has no diff suppression, so a bare UUID would diff forever; and a PEM is rejected by the pattern); `dns.fqdns` unique lowercase FQDNs; `waf.mode` in `log_only`/`enable`/`disable`; `waf.paranoia_level` 1..4; `waf.exclusion_rule_ids` unique whole numbers >= 1; `plan_name` in the three names. The secret region must match the provider region (the stage sends the provider region with each secret); stated in the input description.

### Preconditions (resources)

1. `scaleway_edge_services_dns_stage.this`: a WAF requires a TLS or a cache stage (the DNS stage cannot point at a WAF).
2. `scaleway_edge_services_dns_stage.this`: `dns.wildcard_domain` requires at least one FQDN, a custom certificate (`tls != null && !tls.managed_certificate`) and `plan_name != "starter"`.
3. `scaleway_edge_services_tls_stage.this`: `managed_certificate = true` forbids `secret_ids`; `managed_certificate = false` needs at least one.
4. `origin` exactly one of `s3`/`lb` is validated at variable level only (no resource precondition needed).

### Checks (`checks.tf`, warnings)

- `tls_disabled`: `tls = null` with custom FQDNs (plain HTTP).
- `waf_not_enforcing`: `waf = null` or `waf.mode != "enable"`.
- `origin_plaintext`: `origin.lb.is_ssl = false`.
All depend on input values only, so they are known at plan time and tested with `command = plan`.

### Stage chain (`locals.tf`)

```
dns -> tls -> cache -> waf -> backend
```
`local.backend_id`, `local.waf_id`, `local.cache_id`, `local.tls_id` (null when absent) and, for each stage, `next` picked by `coalesce`-style `try()` over the stages below it: tls gets one of `cache_stage_id`, `waf_stage_id`, `backend_stage_id` (the first non-null, the others `null`); cache `waf_stage_id` or `backend_stage_id`; dns `tls_stage_id`, `cache_stage_id` or `backend_stage_id`; waf always `backend_stage_id`. The WAF sits behind the cache here because the provider's cache and TLS stages can point at a WAF stage while the WAF stage points at "the backend stage": cache hits are served without a WAF pass; `waf = {}` with `cache = null` puts the WAF directly behind TLS. Optional stages use `for_each` over `local.<stage>` (`{ this = var.<stage> }` or `{}`), so addresses are `scaleway_edge_services_waf_stage.this["this"]`.

### What lands in state

Pipeline id, name, description, status, timestamps, project id; stage ids and pointers; origin config (bucket name and region, LB and frontend zonal ids); FQDNs, `default_fqdn`, `type`; TLS `managed_certificate`, secret ids, `certificate_expires_at`; WAF mode, paranoia level, exclusion rules; cache TTL; plan name. None of it is secret: a custom certificate stays in Secret Manager (the module takes a secret id, never a PEM, so no write-only argument is involved; `grep WriteOnly internal/services/edgeservices/*.go` is empty). No input or output is sensitive.

### No perpetual diff

- Optional+Computed pointer arguments (`backend_stage_id`, `cache_stage_id`, ... on tls/dns/cache) are sent as `null` when not used: the server value is kept, no diff. Exactly one is sent.
- `s3_backend_config.bucket_region` is always sent (see Inputs); `is_website`, `has_websocket`, `include_cookies` are always sent explicitly (`false` equals the unset value anyway).
- LB ids in zonal form (the form read back). TLS secret ids in regional form (the form read back).
- `fqdns` read-back keeps the order of the configured list (provider `ResourceDNSStageRead` merges with the prior state).
- WAF exclusion rule ids are sent sorted ascending, so a server that returns them sorted does not diff against an unsorted input; the real run uses an unsorted input to prove it.
- `certificate_expires_at`, `status`, timestamps are computed only. `updated_at` changes server-side do not diff (computed).
- Verified by the empty second plan in the real run.

### Replacement behaviour

Origin type change replaces the backend stage (2.87.0) and the stages pointing at it are updated in place. Adding or removing an optional stage (WAF, cache, TLS) re-points the neighbouring stages by update; the provider keeps stale computed pointers in state until the next refresh, so the first plan after such a change may show one extra in-place update on the neighbour; this is documented in the README and is **not** exercised by the real run (it applies, re-plans and destroys one shape). Changing `project_id` replaces everything (`ForceNew` on all resources). Changing `plan_name` re-selects the plan in place.

### Test fixture decisions (Phase C)

- Origin: an Object Storage bucket with one test object, not a Load Balancer: no extra billable resource, no IP, no backend server to run. The LB origin is covered by unit tests only (documented limitation in TESTING.md).
- Origin lock-down (finding of the real test, 2026-11-28): Scaleway documents that a private bucket can be an origin if the served objects are public, except with the bucket website feature where objects stay private. Measured: with the website feature and a private object Edge Services got `AccessDenied` (403 from Object Storage, 6+ minutes); with the bucket private, no website, and `public-read` on the single test object it serves 200. No principal for Edge Services is documented for a bucket policy. The fixture therefore uses the narrowest variant that works (`object_acl`: bucket private, one public-read object, no sensitive data); the README does not recommend it for consumers and states the limitation honestly (SECURITY.md flags it).
- Domain: `edge-<suffix>.edge.tfmod-it.leminnov.net` as a CNAME to `default_fqdn` in the `leminnov.net` zone (`scaleway_domain_record`, created and destroyed by the fixture, nothing else in that zone touched); P1: `run.sh` parses the plan JSON and aborts unless every domain record change is a pure create or delete in `leminnov.net` under `tfmod-it` with the run suffix. The `run.sh` smoke checks go through the default endpoint `<pipeline id>.svc.edge.scw.cloud` over HTTPS (it serves as soon as its DNS name exists) and the WAF probe uses it too; the custom domain is checked on plain HTTP (the pipeline recognises the host through the CNAME and redirects to HTTPS) and its HTTPS request is informational, see the known issue in Risks.
- P3: `run.sh` aborts when `scw edge-services plan get` is not `unknown_name` or a pipeline exists, re-checks right before `apply`, and after destroy FAILS unless the plan is `unknown_name` again.
- Leak proof: nothing the module handles is secret, so the needle is the real credential of the run, the Scaleway secret key (read from the environment into a 0600 file under `$work`, never in argv), plus a `PRIVATE KEY` marker; positive control first; searched in the plan JSON, every unzipped plan member, state, outputs and logs. This replaces the earlier "no certificate text" check, which could not fail.

## Risks / Trade-offs

- **The plan cannot be unsubscribed while the server still deletes the pipeline** (`Can't delete plan while there is active pipeline`, seen on destroy): the destroy of the plan right after the pipeline fails once and succeeds on a retry a few seconds later; the module cannot wait without an extra provider, so the fixture retries and the README says to re-run the destroy.
- **Plan subscription is project-wide and billed monthly** (Starter 0.99 EUR + WAF 4 EUR public list prices, prorated daily): a second module instance, or other pipelines, in the same project are affected by a destroy. Mitigated by opt-in and documentation, not by code.
- **Known issue (observed 2026-11-28, two runs and a 40-minute debug stack): the managed Let's Encrypt certificate of a custom domain was never issued.** The pipeline reports `dns_cname_dont_exist` ("CNAME does not exist") although the CNAME (`<pipeline id>.svc.edge.scw.cloud.`, TTL 60) resolves identically from 1.1.1.1, 8.8.8.8 and the zone nameservers, the TLS stage stays `active` with `certificate_expires_at = null` and HTTPS on the custom domain fails the handshake; plain HTTP on the domain is recognised (302 to HTTPS). Re-setting the FQDN, touching the pipeline, the TLS stage (`managed_certificate=true`) and the backend stage did not trigger issuance; the error cleared once (about 9 minutes after creation, right after a backend change) without a certificate following. The module keeps the managed-certificate path (it is the provider-supported way), the default endpoint serves HTTPS, and custom-domain certificate issuance is **not verified in v1.0.0**. Custom certificates from Secret Manager are untested too.
- **Unverified until the real run** (each is a spec scenario that may be amended in Phase C, never silently): a TLS stage on the default endpoint without custom FQDN is accepted by the API; `cache.ttl` minimum of 1; the managed certificate cannot serve a wildcard; Edge Services can read the private bucket; the `pipeline`/`stage` name constraints (`name` pattern kept conservative).
- Cache in front of the WAF means cached objects are not re-inspected; accepted, matches the provider's stage model.
- Stage toggling after the first apply is best effort (see Replacement behaviour).
