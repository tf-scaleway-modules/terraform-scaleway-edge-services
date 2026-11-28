# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                                  OUTPUTS                                     ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

output "project_id" {
  description = "The Project ID the pipeline was created in."
  value       = scaleway_edge_services_pipeline.this.project_id
}

output "plan_name" {
  description = "The subscription plan managed by the module, or null when plan_name is not set."
  value       = one([for p in scaleway_edge_services_plan.this : p.name])
}

output "pipeline_id" {
  description = "The ID of the pipeline."
  value       = scaleway_edge_services_pipeline.this.id
}

output "pipeline_status" {
  description = "The status of the pipeline."
  value       = scaleway_edge_services_pipeline.this.status
}

output "backend_stage_id" {
  description = "The ID of the backend stage (the origin)."
  value       = scaleway_edge_services_backend_stage.this.id
}

output "waf_stage_id" {
  description = "The ID of the WAF stage, or null when waf = null."
  value       = local.waf_id
}

output "cache_stage_id" {
  description = "The ID of the cache stage, or null when cache = null."
  value       = local.cache_id
}

output "tls_stage_id" {
  description = "The ID of the TLS stage, or null when tls = null."
  value       = local.tls_id
}

output "certificate_expires_at" {
  description = "Expiration date of the TLS certificate, or null without a TLS stage (a managed certificate is issued after the CNAME of the custom domain resolves)."
  value       = one([for s in scaleway_edge_services_tls_stage.this : s.certificate_expires_at])
}

output "dns_stage_id" {
  description = "The ID of the DNS stage (the head of the pipeline)."
  value       = scaleway_edge_services_dns_stage.this.id
}

output "default_fqdn" {
  description = "The default endpoint of the pipeline (<pipeline id>.svc.edge.scw.cloud unless the API reports another): the CNAME target of the custom domains in dns.fqdns."
  value       = local.default_fqdn
}

output "fqdns" {
  description = "The custom domains of the pipeline."
  value       = scaleway_edge_services_dns_stage.this.fqdns
}

output "endpoint_url" {
  description = "URL of the pipeline: the first custom domain, else the default endpoint; https when a TLS stage exists, http otherwise."
  value       = "${local.has_tls ? "https" : "http"}://${length(var.dns.fqdns) > 0 ? var.dns.fqdns[0] : local.default_fqdn}"
}
