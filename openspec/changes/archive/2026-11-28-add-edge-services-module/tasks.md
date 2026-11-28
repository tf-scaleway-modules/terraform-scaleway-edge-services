## 1. Module code

- [x] 1.1 `versions.tf`: `required_version = ">= 1.11.0"`, provider `scaleway/scaleway` `~> 2.93`, no `provider`/`backend` block
- [x] 1.2 `variables.tf`: the 9 inputs of the `module-contract` spec, grouped by theme, every `description` and `type`, every variable-level validation with the messages of the specs (`project_id`, `name`, `origin`, `cache.ttl`, `tls.secret_ids`, `dns.fqdns`, `waf.mode`/`paranoia_level`/`exclusion_rule_ids`, `plan_name`); `# DEVIATION(terraform-variables)` on the `waf` and `tls` defaults
- [x] 1.3 `locals.tf`: optional-stage maps for `for_each`, the stage chain (`backend_id`, `waf_id`, `cache_id`, `tls_id`, next-stage ids with exactly one set per stage), sorted exclusion rule ids, `fqdns` as `null` when empty
- [x] 1.4 `main.tf`: `scaleway_edge_services_plan.this` (only with `plan_name`), pipeline (`depends_on` the plan), backend, WAF, cache, TLS, DNS stage and head stage; preconditions of the design (WAF reachability, wildcard, TLS managed/custom, origin xor); `# DEVIATION(terraform-security)` where the plan overwrite is documented
- [x] 1.5 `checks.tf`: `tls_disabled`, `waf_not_enforcing`, `origin_plaintext`
- [x] 1.6 `outputs.tf`: the 13 outputs of the `module-contract` spec, `endpoint_url` and `try()`-null for absent stages, grouped in `main.tf` order

## 2. Unit tests (`tests/main.tftest.hcl`, mock provider)

- [x] 2.1 Happy paths: defaults (full chain), S3 origin, LB origin, custom certificate, WAF `log_only`, `cache = null`, `tls = null`, `waf = null`, backend only, custom FQDN, `plan_name`, project/description passthrough; assert each stage's next-stage pointer for every chain shape and the sorted exclusion rules
- [x] 2.2 One `expect_failures` run per variable validation (project_id, name x2, origin none/both, bucket_region, bucket_name, LB id not zonal, cache.ttl 0 and 1.5, secret id PEM, FQDN invalid and duplicate, waf.mode, paranoia_level, exclusion rules duplicate and 0, plan_name) and per precondition (WAF without TLS/cache, wildcard without FQDN, wildcard with managed certificate, wildcard on starter, managed + secrets, neither managed nor secrets)
- [x] 2.3 One run per check (`tls_disabled`, `waf_not_enforcing` for `waf = null` and for `log_only`, `origin_plaintext`) asserting the warning, and one clean configuration raising none (all `command = plan`)
- [x] 2.4 Output runs: default endpoint, custom domain https, custom domain without TLS (`http://`), absent stage outputs `null`, `plan_name` output

## 3. Examples

- [x] 3.1 `examples/minimal`: `versions.tf`, `providers.tf`, `main.tf`, `outputs.tf`, README; S3 origin, everything else default
- [x] 3.2 `examples/complete`: same files; S3 origin with bucket and object, custom domain with a managed certificate and the CNAME as a comment/caller-side resource, WAF with exclusion rules, cache TTL, `plan_name = "starter"` commented with its billing warning; the provider block lives in `providers.tf` only

## 3b. Integration fixture and CI

- [x] 3b.1 `tests/integration/`: `main.tf` (variables inline as in `scaleway-redis`), `versions.tf` (empty `backend "local"`), `providers.tf`, `outputs.tf`; the fixture creates a private bucket and one test object with `public-read` (the narrowest variant Edge could read, see design; fixture only), the `starter` plan through the module, the module (S3 origin, WAF `enable` PL1 with unsorted exclusion rules `[942100, 920350]`, cache, managed TLS, DNS `edge-<suffix>.edge.tfmod-it.leminnov.net`), and a CNAME `scaleway_domain_record` in zone `leminnov.net` (name `edge-<suffix>.edge.tfmod-it`, data `<default_fqdn>.`)
- [x] 3b.2 `tests/integration/run.sh`: bash, `set -euo pipefail; set +x`, trap `cleanup` on EXIT, `trap 'exit 130' INT`, `trap 'exit 143' TERM`; suffix `tfmod-edge-services-it-<CI_PIPELINE_ID|epoch>`; modes `owner` and `least` (`SKIPPED` when `*_LEAST` unset); pre-flight (plan `unknown_name`, no pipeline), re-checked right before apply; plan, then the P1 DNS-scope guard on the plan JSON (pure create/delete in `leminnov.net`, name under `tfmod-it` with the run suffix, else abort); apply, `scw` assertions (pipeline, head stage, WAF mode/paranoia/exclusion rules, TLS managed, DNS FQDN, backend bucket, current plan `starter`, DNS record), HTTPS smoke check through the default endpoint `<pipeline id>.svc.edge.scw.cloud` retried for up to 15 minutes (the test object body compared), WAF probe (XSS payload blocked 403), custom domain recognised over HTTP (redirect to HTTPS on the host), custom-domain HTTPS informational (known issue), the unsorted-exclusion-rules proof via the empty second plan, `tofu plan -detailed-exitcode` == 0, destroy (output captured, printed filtered on failure; on a failed destroy remove everything in the work dir except the state), then the leftover listing filtered on THIS run (pipelines, bucket, DNS record, current plan back to `unknown_name`), list only, "listing failed" if `scw` fails. Nothing the module handles is secret: the leak proof uses the real Scaleway secret key (0600 file under `$work`, never argv) and a `PRIVATE KEY` marker as needles, positive control first, over the plan JSON, every unzipped plan member, state, outputs and logs; after destroy FAIL (not list) unless `scw edge-services plan get` is `unknown_name`; a surviving `tfmod-it` record is flagged loudly on a failed destroy
- [x] 3b.3 `mise.toml`: `[tools]` unchanged; tasks unchanged (`test-integration` runs owner then least)
- [x] 3b.4 `.gitlab/integration.yml`: byte-identical to `scaleway-redis` (its `apk add` already provides bash, curl, python3, unzip; `timeout: 45m` covers the measured 2 to 3 minute run)
- [x] 3b.5 CI unit suite: the kit's `validate:opentofu` / `validate-opentofu` run `tofu test` (kit files byte-identical to `scaleway-redis`, `cmp` verified)
- [x] 3b.6 `TESTING.md`: suites, costs (Starter plan 0.99 EUR/month + WAF 4 EUR/month list prices, maybe billed for the full month), duration, known limitations (LB origin only unit-tested, stage toggling not exercised, wildcard and professional plan not exercised), leftover handling
- [x] 3b.7 `SECURITY.md`: what lands in state, plan overwrite/unsubscribe, deviations, least-privilege permission sets for the `least` run (to verify with `scw iam permission-set list`: `EdgeServicesFullAccess`, `ObjectStorageFullAccess` or the narrower bucket/objects sets, `DomainsDNSFullAccess`), CI variables protected, masked, scoped to environment `scaleway-sandbox`, no invented mailbox

## 4. Documentation

- [x] 4.1 `README.md` with the exact header, license and disclaimer of the brief; usage `source = "git::https://github.com/tf-scaleway-modules/terraform-scaleway-edge-services.git?ref=v1.0.0"`, no GitLab mention; sections: features, usage (minimal and custom domain with the CNAME), the stage chain diagram, plan subscription (project-wide, billed, import, destroy), custom certificate via Secret Manager, WAF modes, replacement behaviour, what lands in state, compatibility table (Module, OpenTofu, Terraform, Provider, Examples applied; "not yet applied" until Phase C), terraform-docs block
- [x] 4.2 `AGENTS.md`, `SECURITY.md`, `TESTING.md`, `openspec/config.yaml` rewritten for this module (no rdb/redis text)
- [x] 4.2b README and `SECURITY.md`: origin lock-down (LB ACL on `ips_edge_services`, private bucket, narrowest fallback if used), dangling CNAME / subdomain takeover (caller removes its records), destructive edits table (`project_id`, origin type, `plan_name`); input descriptions of `project_id`, `origin`, `plan_name` state their replacement or project-wide effect; `origin_plaintext` check text names the lock-down
- [x] 4.3 Main specs `Purpose` lines written at archive (no TBD)

## 5. Validation (no task is done while these fail)

- [x] 5.1 `tofu fmt -check -recursive`
- [x] 5.2 `tofu init -backend=false && tofu validate` and `terraform init -backend=false && terraform validate` at the root, in each example and in `tests/integration`
- [x] 5.3 `tflint --init && tflint --recursive`
- [x] 5.4 `tofu test` (mock provider)
- [x] 5.5 `mise run scan` (trivy config and fs)
- [x] 5.6 `bash -n` and `shellcheck` on `tests/integration/run.sh` and `scripts/openspec-setup.sh`
- [x] 5.7 `git add -N .; pre-commit run -a` twice (terraform-docs regeneration), then `git reset -q`
- [x] 5.8 `mise run spec-validate`
- [x] 5.9 Kit files compared with `scaleway-redis` (`cmp`): identical except `.cliff.toml` URL

## 6. Real-account test (Phase C, user-approved: Starter plan + WAF only, DNS only under `tfmod-it.leminnov.net`, region `fr-par`)

- [x] 6.0 Fixture origin mode: bucket website with a private object tried first (AccessDenied), fallback public-read ACL on the single test object only (works); reported
- [x] 6.1 Pre-flight: current plan `unknown_name`, no pipeline in the project, no record under `edge*.edge.tfmod-it` in `leminnov.net`
- [x] 6.2 `mise run test-integration` (owner): apply, assertions, HTTPS smoke check returns the object, empty second plan, destroy including the plan unsubscription, leftover listing empty (pipelines, bucket, DNS record, plan back to `unknown_name`)
- [x] 6.3 `examples/complete` apply, empty second plan, destroy (the plan line stays commented: the fixture already covered the subscription), listing empty
- [x] 6.4 Record the findings (private bucket readable or fallback used, TLS on default endpoint, certificate issuance time, amended spec scenarios) and fill the README compatibility table (provider 2.93.0, OpenTofu 1.13.10, date)
- [x] 6.5 Estimate: one `owner` run takes about 10 to 25 minutes (pipeline and stages seconds, managed certificate issuance after the CNAME resolves a few minutes to ~15, destroy a few minutes) and costs well under 1 EUR at list price (Starter 0.99 EUR + WAF 4 EUR; Scaleway prorates daily, so a run of under an hour costs a small fraction); bucket, object, DNS record are cents; the `least` mode is skipped until its keys exist

## 7. Commit and release

- [x] 7.1 Commit subject that reads as the CHANGELOG line (for example `Add the Scaleway Edge Services module (pipeline, WAF, cache, TLS, DNS, optional plan)`), no breaking change (initial release); orchestrator commits, signs and tags `v1.0.0`; `mise run changelog` at release
- [x] 7.2 Archive the change with `openspec-archive-change` (replace the `TBD` Purpose of each main spec)
