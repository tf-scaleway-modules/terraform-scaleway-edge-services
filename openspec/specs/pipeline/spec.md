# pipeline Specification

## Purpose
The Edge Services pipeline, the always-present DNS stage and head stage that make it serve traffic, the dns -> tls -> cache -> waf -> backend stage chain and the WAF reachability guard.

## Requirements

### Requirement: Single pipeline
The module SHALL create exactly one `scaleway_edge_services_pipeline` named `this` with `name`, `description` and `project_id`; `project_id = null` leaves the provider default. When `plan_name` is set the pipeline SHALL depend on the plan resource, so the subscription exists before the pipeline and is removed after it.

#### Scenario: Minimal pipeline
- **WHEN** `name` and `origin` are set
- **THEN** one pipeline is planned with that name and no description

#### Scenario: Plan ordering
- **WHEN** `plan_name = "starter"`
- **THEN** the plan resource is created before, and destroyed after, the pipeline

### Requirement: Head stage
The module SHALL always create the DNS stage and one `scaleway_edge_services_head_stage` named `this` whose `head_stage_id` is the DNS stage, because a pipeline without a head stage serves no traffic.

#### Scenario: Pipeline serves traffic
- **WHEN** the module is applied
- **THEN** the pipeline has the DNS stage as head and reports no `pipeline_missing_head_stage` error

#### Scenario: Destroy order
- **WHEN** the module is destroyed
- **THEN** the head stage is removed before the DNS stage

### Requirement: Stage chaining
Each stage SHALL point at the next stage that exists, in the order dns, tls, cache, waf, backend: the DNS stage at the TLS stage, else the cache stage, else the backend stage; the TLS stage at the cache stage, else the WAF stage, else the backend stage; the cache stage at the WAF stage, else the backend stage; the WAF stage at the backend stage. Exactly one next-stage argument is set on each stage.

#### Scenario: Full chain
- **WHEN** `waf`, `cache` and `tls` are set
- **THEN** dns points at tls, tls at cache, cache at waf and waf at the backend

#### Scenario: No cache
- **WHEN** `cache = null` with `waf` and `tls` set
- **THEN** tls points at the WAF stage

#### Scenario: Backend only
- **WHEN** `waf = null`, `cache = null` and `tls = null`
- **THEN** the DNS stage points at the backend stage

### Requirement: WAF reachability guard
A WAF stage SHALL be rejected at plan time when neither a TLS nor a cache stage exists, because the DNS stage cannot point at a WAF stage.

#### Scenario: WAF without TLS or cache
- **WHEN** `waf = {}`, `cache = null` and `tls = null`
- **THEN** the plan is rejected with "The WAF stage needs a TLS or a cache stage in front of it (the DNS stage cannot point at a WAF stage): keep tls or cache, or set waf = null."
