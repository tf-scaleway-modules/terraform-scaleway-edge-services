# plan Specification

## Purpose
The optional, explicit, project-level Edge Services subscription plan: when it is managed, its overwrite, unsubscribe and billing semantics, how to adopt an existing subscription, and the wildcard-domain plan guard.

## Requirements

### Requirement: Explicit plan subscription
The module SHALL create `scaleway_edge_services_plan.this` only when `plan_name` is set, with `name = plan_name` and `project_id`. `plan_name` SHALL be one of `starter`, `professional`, `advanced`. With `plan_name = null` the module neither reads nor changes the project subscription.

#### Scenario: No plan by default
- **WHEN** `plan_name` is not set
- **THEN** no plan resource is planned

#### Scenario: Starter plan
- **WHEN** `plan_name = "starter"`
- **THEN** one plan resource named `starter` is planned and `plan_name` is exposed as an output

#### Scenario: Unknown plan name
- **WHEN** `plan_name = "free"`
- **THEN** the plan is rejected with "plan_name must be one of starter, professional, advanced."

### Requirement: Project-wide, billed semantics are documented
The plan is a project-level singleton billed monthly: creating the resource selects the plan and overwrites an existing subscription, changing `plan_name` re-selects it in place (upgrade or downgrade), and destroying the resource unsubscribes the whole project. The `plan_name` description, the README and `SECURITY.md` SHALL state this and say that only one module instance per project may set `plan_name`.

#### Scenario: Destroy
- **WHEN** a configuration with `plan_name` set is destroyed
- **THEN** the pipeline is destroyed first and the project is then unsubscribed

#### Scenario: Innocent edit removes the subscription
- **WHEN** `plan_name` is changed from `"starter"` to `null`
- **THEN** the plan shows the plan resource destroyed, and the `plan_name` description says this unsubscribes the whole project

### Requirement: Adopting an existing subscription
The documentation SHALL name the import path for a project that already has a plan, `import { id = "<project_id>/<plan_name>" }`, to be used before the first apply so that the module does not overwrite the subscription.

#### Scenario: Existing subscription
- **WHEN** a project already has a plan and the caller wants the module to manage it
- **THEN** the documentation instructs an `import` of `<project_id>/<plan_name>` before the first apply, and the first plan shows no change

### Requirement: Wildcard domains need a plan that includes them
`dns.wildcard_domain = true` SHALL be rejected at plan time when `plan_name = "starter"`, because the Starter plan does not include wildcard domains (`scw edge-services plan list`: `wildcard_domain: false`).

#### Scenario: Wildcard on Starter
- **WHEN** `plan_name = "starter"` and `dns = { fqdns = ["example.com"], wildcard_domain = true }`
- **THEN** the plan is rejected with "Wildcard domains are not included in the starter plan: use professional or advanced."
