output "endpoint_url" {
  description = "URL of the pipeline (the custom domain when set)."
  value       = module.edge.endpoint_url
}

output "default_fqdn" {
  description = "The default endpoint, the CNAME target of the custom domain."
  value       = module.edge.default_fqdn
}

output "pipeline_id" {
  description = "The ID of the pipeline."
  value       = module.edge.pipeline_id
}

output "stage_ids" {
  description = "The stage ids of the pipeline (used by the real-account test)."
  value = {
    backend = module.edge.backend_stage_id
    waf     = module.edge.waf_stage_id
    cache   = module.edge.cache_stage_id
    tls     = module.edge.tls_stage_id
    dns     = module.edge.dns_stage_id
  }
}
