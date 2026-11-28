## Why

Teams need one reviewed, secure-by-default way to put Scaleway Edge Services (CDN, TLS, WAF) in front of an Object Storage bucket or a Load Balancer. Hand-written `scaleway_edge_services_*` code tends to forget the head stage (the pipeline then serves nothing), ships plain HTTP on custom domains, leaves the WAF off, and silently subscribes or cancels a project-wide, monthly-billed plan.

## What Changes

First release, semver **major 1.0.0** (initial release, `terraform-versioning`); nothing existing changes.

- One `scaleway_edge_services_pipeline.this`, one backend stage (`origin`: an Object Storage bucket **or** a Load Balancer), one DNS stage (always: the head of the pipeline) and the `scaleway_edge_services_head_stage.this` that makes the pipeline serve traffic.
- Optional stages, each enabled by default except where noted and disabled with `null`: WAF (`waf`, **on by default, mode `enable`, paranoia level 1**), cache (`cache`, TTL 3600), TLS (`tls`, **managed Let's Encrypt certificate by default**, or a custom certificate given as Secret Manager secret ids, never a PEM).
- Stage chaining is computed: dns -> tls -> cache -> waf -> backend, each stage pointing at the next one that exists. A WAF needs a TLS or a cache stage in front of it (the DNS stage cannot point at a WAF stage).
- Custom domains: `dns.fqdns`; the module outputs `default_fqdn`, the CNAME target. DNS records are the caller's business (the module never creates a record).
- Subscription plan: `plan_name` (`null` by default: nothing is subscribed). The plan is project-level and billed monthly; setting it subscribes, changing it re-selects, removing it unsubscribes the whole project. Documented, not guardable at plan time (no data source for the current plan).
- Checks (plan-time warnings): custom domain without TLS stage (plain HTTP), WAF off or not enforcing, plain-HTTP origin on a Load Balancer.
- Outputs: `project_id`, `pipeline_id`, `pipeline_status`, `backend_stage_id`, `waf_stage_id`, `cache_stage_id`, `tls_stage_id`, `dns_stage_id`, `default_fqdn`, `fqdns`, `endpoint_url`, `certificate_expires_at`, `plan_name`.
- Testing: unit suite (`tofu test`, mock provider) in CI; real fixture `tests/integration/` with `run.sh` (owner and least-privilege modes) and `mise run test-integration`; `TESTING.md`; examples `minimal` and `complete`; README compatibility table filled after the real-account run.
- Repository kit copied byte-identical from `scaleway-redis` (CI, pre-commit, mise, skills, `.cliff.toml` with its repo URL).
- State: no secret. State holds the pipeline and stage ids/attributes, the FQDNs, the TLS secret ids (references, not secret material) and the plan name (see design).

Not in v1.0.0: route stage (rules routing to several origins), Serverless Container and Function origins (the provider supports them since 2.76.0), cache purge requests (an imperative action, not state), data sources.

## Capabilities

### New Capabilities

- `module-contract`: tool and provider floors, no provider/backend block, input and output contract, defaults, project and name validation, what lands in state, empty second plan, test contract.
- `pipeline`: the pipeline, the head stage, the stage chain and its guard.
- `stages`: origin (S3 or Load Balancer), cache, TLS (managed or custom), DNS and WAF stages, their validations and checks.
- `plan`: the optional, explicit, project-level subscription plan and its destroy/overwrite semantics.

### Modified Capabilities

None.

## Impact

- New HCL in the repo root (`versions.tf`, `variables.tf`, `main.tf`, `locals.tf`, `outputs.tf`, `checks.tf`), `tests/main.tftest.hcl`, `examples/minimal`, `examples/complete`, README.
- Depends on provider `scaleway/scaleway ~> 2.93` and OpenTofu/Terraform >= 1.11.0.
- A real-account test (Phase C, Starter plan + WAF, S3 origin, fr-par, DNS only under `tfmod-it.leminnov.net`) creates and destroys billable resources; estimate in the tasks.
- Standards applied: `quality-simplicity`, `quality-efficiency`, `quality-security`, `quality-production-readiness`, `terraform-providers`, `terraform-variables`, `terraform-outputs`, `terraform-security`, `terraform-versioning`, `terraform-testing`.
