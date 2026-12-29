# Testing

Two suites: unit tests that never contact Scaleway, and an integration fixture that applies the module to a real account. Run the cheap checks first.

## Format, lint, validate, scan

```sh
tofu fmt -check -recursive
tflint --init && tflint --recursive
tofu init -backend=false && tofu validate
for d in examples/*/ tests/integration/; do (cd "$d" && tofu init -backend=false && tofu validate); done
mise run scan     # trivy config and trivy fs, as the Trivy CI job
```

`pre-commit run -a` runs the formatting and lint hooks and regenerates the terraform-docs block of the README.

## Unit tests

```sh
mise run test     # tofu test
```

`tests/main.tftest.hcl` uses `mock_provider "scaleway"`, so it needs no account, no key and no network beyond `tofu init`. It covers:

- the defaults and the stage chain for every shape (full chain, no cache, no TLS, WAF behind TLS only, backend only), with the next-stage pointer of each stage;
- S3 and Load Balancer origins, managed and custom certificates, custom domains, WAF modes and sorted exclusion rules, the plan resource;
- one rejected-input run per validation block and per precondition, each valid except for the rule under test;
- one run per `check` in `checks.tf` (`expect_failures = [check.<name>]`) and a clean configuration that raises none;
- the outputs (`command = apply` on the mock provider).

CI runs the suite in the `validate-opentofu` job (GitHub Actions).

## Integration tests

`tests/integration/` applies the module to a real Scaleway account (region `fr-par`). It is run by `mise run test-integration` and by the `integration` GitHub workflow, never by the unit suite. `tests/integration/run.sh` has three modes (`mise run test-examples` runs `complete`):

| Mode | Keys | What it proves |
|------|------|----------------|
| `owner` | `SCW_ACCESS_KEY`, `SCW_SECRET_KEY` | Pre-flight (the project has no plan and no pipeline), re-checked right before apply; the DNS scope guard on the plan JSON (the only domain record is a pure CNAME create under `tfmod-it` in `leminnov.net` with the run suffix); apply of the `starter` plan, a bucket origin (private bucket, one public-read test object), a pipeline with WAF (`enable`), cache, managed TLS and the custom domain `edge-<suffix>.edge.tfmod-it.leminnov.net`; server-side assertions with `scw`; the HTTPS smoke check through the default endpoint returns the test object; the WAF blocks an XSS probe (403); the custom domain is routed through the CNAME to the pipeline (HTTP redirect to HTTPS on the host); no credential and no private key text in plan JSON, unzipped plan file, state, outputs and logs (positive control first); the second plan is empty; destroy including the plan unsubscription (retried: the plan cannot be removed while the pipeline is still being deleted); the plan is `unknown_name` again (FAIL otherwise); no resource of the run is left |
| `complete` | same keys as `owner`, run by `mise run test-examples` | `examples/complete` instead of the fixture (Starter plan, private bucket with one public-read object, custom domain and its CNAME under `tfmod-it`): same pre-flight, DNS guard, server assertions, default-endpoint and WAF checks, empty second plan, guarded destroy and post-destroy plan assertion |
| `least` | `SCW_ACCESS_KEY_LEAST`, `SCW_SECRET_KEY_LEAST`; prints `SKIPPED` when unset | The same flow with the least-privilege keys listed in `SECURITY.md` |

Every name carries the prefix `tfmod-edge-services-it-<suffix>` (the GitHub run ID or the epoch, then the mode). Edge Services resources have no tags. The run destroys what it created on exit, also on failure or interruption (`EXIT`, `INT`, `TERM`). The leftover check only lists resources by prefix and never deletes; a listing that fails is reported as `FAIL: listing failed, leftovers unknown` and never counted as empty; if a destroy fails, `run.sh` prints the listing and the path of the kept state.

Destroys are guarded: the destroy plan is saved, the DNS scope guard requires that the only domain change is the delete of this run's CNAME (any other `scaleway_domain_*` change is refused) and that exact plan is applied (re-planned on each retry). After a failed destroy only the state is kept in the work directory (the file holding the search needles, a copy of the secret key, is removed).

The fixture subscribes the Starter plan of the project and unsubscribes it at the end: it refuses to run when the project already has a plan or a pipeline (it would overwrite or cancel it).

### Cost and duration

Starter plan 0.99 EUR/month and WAF from 4 EUR/month at public list prices (verify on the Scaleway pricing page; the subscription is prorated daily, so one run costs a fraction of one day, well under 1 EUR); the bucket, the object and the DNS record cost cents. A run takes about 2 to 3 minutes: apply 14 s, the default endpoint answers after about 75 s, the first destroy attempt of the plan fails once and the retry 30 s later succeeds. Measured on 2026-11-28; the Starter plan is prorated daily, so a run costs cents.

### Known issue: certificate of the custom domain

The managed certificate of a custom domain was not issued in the 2026-11-28 tests (pipeline error `dns_cname_dont_exist` although the CNAME resolves from 1.1.1.1, 8.8.8.8 and the zone nameservers; `certificate_expires_at` stayed `null` for 40 minutes; touching the pipeline, the TLS stage, the backend stage or re-setting the FQDN changed nothing). The run therefore asserts HTTPS on the default endpoint, the DNS stage with the custom domain and the CNAME routing over HTTP, and only reports the HTTPS request on the custom domain.

### Known limitations

- The null next-stage pointers of a stage cannot be asserted in the unit suite (the mock provider fills computed arguments with random strings): the unit tests assert that each stage points at the right next stage.
- The Load Balancer origin is covered by unit tests only (a Load Balancer adds billable resources and a backend to run).
- Adding or removing an optional stage after the first apply, the professional and advanced plans, wildcard domains and custom certificates are not exercised on a real account.

### Running in CI

The workflow `.github/workflows/integration.yml` needs `SCW_ACCESS_KEY`, `SCW_SECRET_KEY` and `SCW_DEFAULT_PROJECT_ID` (and optionally `SCW_ACCESS_KEY_LEAST` and `SCW_SECRET_KEY_LEAST`) as **secrets of the GitHub environment `scaleway-sandbox`**, created by a maintainer. The environment is restricted to the `main` branch and `v*` tags (deployment branches and tags), so a pull request or any other ref never receives the keys, and only the integration job declares it: no other job (pre-commit, changelog check, release) can read them. The workflow never runs on pull requests. Without the secrets it shows the test job as skipped, with a `SKIPPED` warning. It runs the `owner`, `complete` and `least` modes one after the other on release tags, on pushes to `main` that change `*.tf` or `tests/**`, weekly (Monday 03:17 UTC) and on manual dispatch, one run at a time (`concurrency: scaleway-sandbox`), with `tofu` and `scw` downloaded and checksum-verified.

### Running locally

Pass the keys for the command only, from your secret store or `mise.local.toml` (gitignored), never through a committed file:

```sh
SCW_DEFAULT_PROJECT_ID=<project id> SCW_ACCESS_KEY=<key> SCW_SECRET_KEY=<secret> mise run test-integration
```

`MODE=owner tests/integration/run.sh` runs one mode.
