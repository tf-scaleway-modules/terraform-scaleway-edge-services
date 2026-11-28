# module-contract Specification

## Purpose
Supported tool and provider versions, input and output contract, secure defaults, what lands in state, the empty second plan, destructive-edit and dangling-DNS documentation, and the unit, integration and CI test contract (plan, DNS and leak safeguards) of the module.

## Requirements

### Requirement: Supported tool and provider versions
The module SHALL declare `required_version = ">= 1.11.0"` and the provider `scaleway/scaleway` with version constraint `~> 2.93` in `versions.tf`. Both OpenTofu and Terraform SHALL accept the module at that floor; no OpenTofu-only construct is used.

#### Scenario: Older OpenTofu or Terraform
- **WHEN** the module is initialised with OpenTofu or Terraform older than 1.11.0
- **THEN** initialisation fails on the `required_version` constraint

#### Scenario: Provider constraint
- **WHEN** the module is initialised
- **THEN** the `scaleway/scaleway` provider is selected within `~> 2.93`

#### Scenario: Terraform consumer
- **WHEN** the module and each example under `examples/` are initialised with `terraform init -backend=false` and checked with `terraform validate`
- **THEN** validation succeeds, exactly as with OpenTofu

### Requirement: No provider or backend configuration
The module SHALL NOT contain a `provider` block or a `backend` block; the caller configures the Scaleway provider (credentials, default project, default region and zone). Only the examples and the integration fixture declare a provider, each in its own `providers.tf`.

#### Scenario: Caller owns the provider
- **WHEN** a caller uses the module
- **THEN** the Scaleway provider configuration comes from the caller, and the module only declares `required_providers`

### Requirement: Required and optional inputs
The module SHALL expose 9 input variables, of which exactly `name` and `origin` are required; every other input has a default.

#### Scenario: Only required inputs set
- **WHEN** the caller sets `name` and an `origin` with an S3 bucket
- **THEN** the inputs are accepted and a pipeline with a WAF in `enable` mode, a cache stage, a managed-certificate TLS stage, a DNS stage on the default endpoint and the head stage is planned

#### Scenario: Missing required input
- **WHEN** the caller omits `origin`
- **THEN** the configuration is rejected because the variable has no value

### Requirement: Input defaults
The optional inputs SHALL default as follows: `project_id`, `description` and `plan_name` to `null`; `cache` to `{}` (enabled, TTL 3600 s, cookies not cached); `waf` to `{}` (enabled, mode `enable`, paranoia level 1, no exclusion); `tls` to `{}` (managed certificate); `dns` to `{}` (default endpoint only, no wildcard). Setting `cache`, `waf` or `tls` to `null` removes that stage.

#### Scenario: Secure defaults
- **WHEN** the caller sets only the required inputs
- **THEN** `waf.mode` is `enable`, `waf.paranoia_level` is `1` and `tls.managed_certificate` is `true`

#### Scenario: Other defaults
- **WHEN** the caller sets only the required inputs
- **THEN** `project_id`, `description` and `plan_name` are `null`, no plan resource exists and `dns.fqdns` is empty

#### Scenario: Stage removed
- **WHEN** the caller sets `waf = null`
- **THEN** no WAF stage is planned

### Requirement: Input types
Each input SHALL have a declared type: `string` for `project_id`, `name`, `description` and `plan_name`; objects (with `optional()` attributes) for `origin`, `cache`, `waf`, `tls` and `dns`. No input is typed `any`.

#### Scenario: Wrong type
- **WHEN** the caller passes a list to `name`
- **THEN** the configuration is rejected with a type error

### Requirement: Project and name validation
`project_id`, when set, SHALL be a UUID. `name` SHALL start with a letter, contain only letters, digits and hyphens, and be 1 to 63 characters long.

#### Scenario: Invalid project id
- **WHEN** `project_id = "not-a-uuid"`
- **THEN** the plan is rejected with "project_id must be a UUID."

#### Scenario: Name starting with a digit
- **WHEN** `name = "1edge"`
- **THEN** the plan is rejected with "Pipeline name must start with a letter, contain only letters, numbers, and hyphens, and be 1-63 characters."

#### Scenario: Name with an underscore
- **WHEN** `name = "my_edge"`
- **THEN** the plan is rejected with the same message

### Requirement: Outputs
The module SHALL expose these outputs, each with a `description`, none sensitive: `project_id`, `pipeline_id`, `pipeline_status`, `backend_stage_id`, `waf_stage_id`, `cache_stage_id`, `tls_stage_id` (each `null` when the stage is absent), `dns_stage_id`, `default_fqdn` (the CNAME target for custom domains), `fqdns`, `endpoint_url`, `certificate_expires_at` (`null` without TLS) and `plan_name` (`null` when no plan is managed).

#### Scenario: Absent stages
- **WHEN** `waf = null`, `cache = null` and `tls = null`
- **THEN** `waf_stage_id`, `cache_stage_id`, `tls_stage_id` and `certificate_expires_at` are `null`

#### Scenario: Default endpoint derived
- **WHEN** the API leaves `default_fqdn` empty on a DNS stage with custom domains
- **THEN** the `default_fqdn` output is `<pipeline id>.svc.edge.scw.cloud`, the CNAME target

#### Scenario: Plan name
- **WHEN** `plan_name = "starter"`
- **THEN** the `plan_name` output is `starter`

### Requirement: Endpoint URL output
`endpoint_url` SHALL be `https://` plus the first custom domain, or the default endpoint when none is set, and `http://` instead when there is no TLS stage.

#### Scenario: Default endpoint
- **WHEN** `dns.fqdns` is empty
- **THEN** `endpoint_url` is built from `default_fqdn`

#### Scenario: Custom domain without TLS
- **WHEN** `dns.fqdns = ["cdn.example.com"]` and `tls = null`
- **THEN** `endpoint_url` is `http://cdn.example.com`

### Requirement: What lands in state
The module SHALL hold no secret: no input is sensitive, no certificate or private key is accepted (a custom certificate is a Secret Manager secret id), and no output is sensitive. State SHALL contain the pipeline and stage attributes, the FQDNs, the TLS secret ids (references) and the plan name.

#### Scenario: Custom certificate
- **WHEN** a custom certificate is configured
- **THEN** only the Secret Manager secret ids are stored in state and plan, never the certificate or key

#### Scenario: Secret-bearing input
- **WHEN** a PEM is passed as a secret id
- **THEN** the plan is rejected because the value is not a `<region>/<uuid>` secret id

### Requirement: Empty second plan
Every value sent to the provider SHALL be in the form the server reads back, so that a second plan after apply is empty: ids of Load Balancers and frontends as zonal ids, TLS secrets as regional ids, WAF exclusion rule ids in ascending order, `fqdns` as given.

#### Scenario: Re-plan after apply
- **WHEN** the module is applied and planned again without changes
- **THEN** the second plan has no change

### Requirement: Destructive edits are documented
Every edit that replaces data or deletes a project-wide singleton SHALL be spelled out in the input description and the README: changing `project_id` replaces every resource; changing the origin between `s3` and `lb` replaces the backend stage; `plan_name` set to `null` or the module destroyed unsubscribes the whole project; changing `plan_name` re-selects the plan (upgrade or downgrade).

#### Scenario: Reader of the input description
- **WHEN** the descriptions of `project_id`, `origin` and `plan_name` are read
- **THEN** each states its replacement or project-wide effect

### Requirement: Caller DNS is not removed with the module
The README and `SECURITY.md` SHALL state that destroying the module releases `default_fqdn` while the caller's CNAME (and any other record) keeps pointing at it, that removing those records is the caller's job, and that a dangling CNAME to a released name is a subdomain-takeover risk.

#### Scenario: Module destroyed
- **WHEN** the module is destroyed and the caller's CNAME remains
- **THEN** the documentation tells the caller to delete the record in the same change

### Requirement: Unit, integration and CI test contract
The repository SHALL hold `tests/main.tftest.hcl` (mock provider, no account; a rejected-input run per validation and precondition, a run per check with and without the warning, output assertions), `tests/integration/` (real-account fixture with `run.sh`, modes `owner` and `least`, the second plan empty, destroy always, leftover listing) and GitHub workflows running the unit suite (`validate-opentofu`) on pull requests and pushes to `main`.

#### Scenario: Unit suite needs no credentials
- **WHEN** `tofu test` runs without Scaleway credentials
- **THEN** it passes using the mock provider

#### Scenario: Integration without keys
- **WHEN** the `scaleway-sandbox` secrets are not set in the GitHub environment
- **THEN** the `integration` workflow prints `SKIPPED` and runs no test, and the unit suite still gates pull requests

#### Scenario: Leftovers
- **WHEN** the integration run ends, successfully or not
- **THEN** every resource named with the run prefix and the DNS record are gone, and the listing proves it; a surviving record under `tfmod-it` is flagged loudly on a failed destroy

### Requirement: Integration entry points
`run.sh` SHALL have modes `owner`, `complete` (`examples/complete`, run by `mise run test-examples`) and `least`. The `integration` workflow SHALL run them, never on pull requests, on release tags, pushes to `main` that change code or tests, a weekly schedule and manual dispatch.

#### Scenario: Pull request
- **WHEN** a pull request is opened
- **THEN** the `integration` workflow does not run

### Requirement: Integration safeguards
`tests/integration/run.sh` SHALL, before any create, abort unless the Edge Services plan of the project is `unknown_name` and the project has no pipeline, re-check that right before `apply`, and after `destroy` assert that the plan is back to `unknown_name`, reporting a FAIL (not a listing) otherwise because a leftover subscription bills monthly.

#### Scenario: Project already has a plan
- **WHEN** the project plan is not `unknown_name` or a pipeline exists
- **THEN** the run aborts before creating anything

#### Scenario: Subscription left behind
- **WHEN** the plan is not `unknown_name` after destroy
- **THEN** the run fails with an explicit message naming the subscription

### Requirement: Integration leftover listing
A leftover listing that fails SHALL fail the run ("listing failed, leftovers unknown") and never count as empty; the plan and leftover assertions SHALL also run after the destroy of the cleanup path.

#### Scenario: Listing fails
- **WHEN** a `scw` listing fails after destroy
- **THEN** the run fails instead of reporting no leftover

### Requirement: Integration DNS scope guard
After `plan -out`, and again on the saved destroy plan (which is the plan applied), `run.sh` SHALL parse the plan JSON and abort unless every `scaleway_domain_record` change is a pure create (apply) or delete (destroy) in zone `leminnov.net` with a name under `tfmod-it` that contains this run's suffix, and no other `scaleway_domain_*` type changes.

#### Scenario: DNS out of scope
- **WHEN** the plan JSON contains a domain record outside `leminnov.net`/`tfmod-it`, without the run suffix, or an update
- **THEN** the run aborts before apply

### Requirement: Integration leak proof
`run.sh` SHALL assert, after a positive control, that no sensitive value of the run (the Scaleway secret key, and any `PRIVATE KEY` text) appears in the plan JSON, every member of the unzipped plan file, the state, the outputs and the logs.

#### Scenario: Positive control
- **WHEN** a planted needle is searched before the real checks
- **THEN** the search must find it, otherwise the run fails
