output "pipeline_id" {
  description = "The ID of the pipeline."
  value       = module.edge.pipeline_id
}

output "stage_ids" {
  description = "The stage ids of the pipeline."
  value = {
    backend = module.edge.backend_stage_id
    waf     = module.edge.waf_stage_id
    cache   = module.edge.cache_stage_id
    tls     = module.edge.tls_stage_id
    dns     = module.edge.dns_stage_id
  }
}

output "default_fqdn" {
  description = "The default endpoint of the pipeline."
  value       = module.edge.default_fqdn
}

output "endpoint_url" {
  description = "The https URL of the custom domain."
  value       = module.edge.endpoint_url
}

output "fqdn" {
  description = "The custom domain."
  value       = local.fqdn
}

output "bucket_name" {
  description = "The origin bucket."
  value       = scaleway_object_bucket.this.name
}

output "record_name" {
  description = "The name of the CNAME record in the leminnov.net zone."
  value       = local.record_name
}

output "plan_name" {
  description = "The subscription plan managed by the module."
  value       = module.edge.plan_name
}
