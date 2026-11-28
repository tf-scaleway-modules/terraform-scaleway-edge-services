terraform {
  # Local state in the temp directory of run.sh (-backend-config="path=...").
  backend "local" {}

  required_version = ">= 1.11.0"

  required_providers {
    scaleway = {
      source  = "scaleway/scaleway"
      version = "~> 2.93"
    }
  }
}
