# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                              VERSION CONSTRAINTS                             ║
# ║                                                                              ║
# ║  Terraform/OpenTofu and provider version requirements.                       ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

terraform {
  required_version = ">= 1.11.0"

  required_providers {
    scaleway = {
      source  = "scaleway/scaleway"
      version = "~> 2.93" # waf exclusion_rules exist from 2.86.0, safe origin type change from 2.87.0
    }
  }
}
