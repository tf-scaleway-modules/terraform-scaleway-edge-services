# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                              PLAN-TIME CHECKS                                ║
# ║                                                                              ║
# ║  Warnings for legal but risky configurations. They never block the plan.     ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

check "tls_disabled" {
  assert {
    condition     = var.tls != null || length(var.dns.fqdns) == 0
    error_message = "There is no TLS stage: the custom domains in dns.fqdns are served over plain HTTP only. Keep the default tls = {} (managed certificate) or give a custom certificate."
  }
}

check "waf_not_enforcing" {
  assert {
    condition     = var.waf != null && var.waf.mode == "enable"
    error_message = "The WAF is absent or not blocking (waf = null, or mode log_only/disable): malicious requests reach the origin. Use waf.mode = \"enable\" once the false positives are excluded."
  }
}

check "origin_plaintext" {
  assert {
    condition     = var.origin.lb == null || var.origin.lb.is_ssl
    error_message = "The Load Balancer origin is reached over plain HTTP: traffic between Edge Services and the Load Balancer is not encrypted. Also lock the frontend down with an ACL matching ips_edge_services (the scaleway-lb module adds match.ips_edge_services), so the Load Balancer cannot be reached around the CDN and the WAF."
  }
}
