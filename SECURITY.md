# Security

## Reporting a vulnerability

Do not open a public issue. Report it privately through
[GitHub private vulnerability reporting](https://github.com/tf-scaleway-modules/terraform-scaleway-edge-services/security/advisories/new).
See the [organization security policy](https://github.com/tf-scaleway-modules/.github/blob/main/SECURITY.md)
for scope and response times.

## What lands in state

| Item | In state | In plan file | Mitigation |
|------|----------|--------------|------------|
| Pipeline, stage ids, pointers, timestamps | Yes (identifiers, not secret) | Yes | None needed |
| Origin configuration (bucket name and region, Load Balancer and frontend ids) | Yes (not secret) | Yes | None needed |
| `dns.fqdns`, `default_fqdn` | Yes (public host names) | Yes | None needed |
| `tls.secret_ids` (custom certificate) | Yes (Secret Manager secret ids: references, not secret material) | Yes | The certificate and its key stay in Secret Manager; the module rejects anything that is not a `<region>/<uuid>` secret id |
| `certificate_expires_at` | Yes (a date) | Yes | None needed |
| WAF mode, paranoia level, exclusion rule ids | Yes (not secret) | Yes | None needed |
| `plan_name` | Yes | Yes | See "Subscription plan" |

The module has no sensitive input and no sensitive output. No Edge Services resource has a write-only argument in provider v2.93.0 (`grep WriteOnly internal/services/edgeservices/*.go` is empty), and none is needed: there is no secret to send. The integration run checks that no certificate or private key text is in the plan JSON, the state or the logs.

State must be stored encrypted with restricted access. `*.tfstate*`, `*.tfvars` and plan files must never be committed.

## Origin exposure (read this before using an Object Storage origin)

- **Object Storage**: in the real test (2026-11-28) Edge Services could only read objects that are `public-read`; a private object returned `AccessDenied` through Edge Services, also with the bucket website feature, and no bucket-policy principal for Edge Services is documented. The origin therefore cannot be locked down to Edge Services: only publish content meant to be public in that bucket, keep the bucket itself private, and remember that the bucket endpoint (`<bucket>.s3.<region>.scw.cloud`) bypasses the CDN and the WAF. The integration fixture makes one test object public-read; nothing sensitive is in it.
- **Load Balancer**: add an ACL on the frontend matching `ips_edge_services` (the `scaleway-lb` module adds `match.ips_edge_services`), otherwise the Load Balancer is reachable around the CDN and the WAF. Use `is_ssl = true`.

## Dangling DNS and subdomain takeover

The module never creates or removes DNS records. Destroying it releases `default_fqdn` (`<pipeline id>.svc.edge.scw.cloud`) while the caller's CNAME keeps pointing at it: removing that record (and any other record of the domain) is the caller's job, in the same change as the destroy. A dangling CNAME to a released name is a subdomain-takeover risk. The integration fixture creates its CNAME under `tfmod-it.leminnov.net` and removes it, and flags any surviving record loudly when a destroy fails.

## Secure defaults

- HTTPS: a TLS stage with a managed Let's Encrypt certificate exists by default. `tls = null` removes it; with custom domains the `tls_disabled` check warns that they are served over plain HTTP.
- WAF: a WAF stage in mode `enable`, paranoia level 1, exists by default. `waf = null` or a mode other than `enable` raises the `waf_not_enforcing` warning.
- Origin: `origin.lb.is_ssl = false` raises the `origin_plaintext` warning. Prefer an Object Storage origin or an HTTPS Load Balancer frontend.
- The WAF sits behind the cache: cached responses are not inspected again.
- Both defaults are documented `DEVIATION(terraform-variables)` (they differ from what the server applies when the argument is omitted).

## Subscription plan

`scaleway_edge_services_plan` is a project-level singleton, billed monthly. The module manages it only when `plan_name` is set:

- creating it selects the plan and overwrites an existing subscription (no plan data source exists in provider 2.93.0, so the module cannot warn or refuse at plan time: documented `DEVIATION(terraform-security)`); to manage a project that already has a plan, `import { to = module.<name>.scaleway_edge_services_plan.this["this"] id = "<project_id>/<plan_name>" }` before the first apply;
- changing `plan_name` re-selects the plan in place (an upgrade or a downgrade);
- destroying it unsubscribes the whole project; the unsubscription is refused while the server still deletes the pipeline (`Can't delete plan while there is active pipeline`), so re-run the destroy if it fails once. A leftover subscription bills monthly: the integration test fails loudly if the plan is not `unknown_name` after destroy. Only one module instance per project may set `plan_name`, and other pipelines in the project are affected by that destroy.

## Least privilege for the integration test

The `least` mode of `tests/integration/run.sh` uses keys limited to what the fixture touches. IAM permission sets
(names verified with `scw iam permission-set list` on 2026-11-28), scoped to the sandbox project:
`EdgeServicesFullAccess` (pipeline, stages, plan), `ObjectStorageFullAccess` (the bucket and the test object; the narrower
`ObjectStorageBucketsRead`/`Write`/`Delete`, `ObjectStorageObjectsRead`/`Write`/`Delete` and `ObjectStorageBucketPolicyFullAccess`
are to be tried in Phase C) and `DomainsDNSFullAccess` for the CNAME record. `SecretManager*` is not needed (managed
certificate). Until the least-privilege keys exist the mode prints `SKIPPED`. The CI keys (`SCW_*` and `SCW_*_LEAST`) are
secrets of the GitHub environment `scaleway-sandbox` (restricted to `main` and `v*` tags), which only the `integration`
workflow declares, and to the sandbox project, rotated at least yearly, and never printed or passed on a command line.
The exact minimal set is finalized and re-verified after the Phase C run.
