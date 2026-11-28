# Minimal: a pipeline in front of an existing Object Storage bucket, on the default
# endpoint (<pipeline id>.svc.edge.scw.cloud). Secure defaults: WAF in mode enable at
# paranoia level 1, cache, TLS stage with a managed certificate. No plan is
# managed: the project must already have an Edge Services subscription.

variable "bucket_name" {
  description = "Name of the existing Object Storage bucket (fr-par) to put behind Edge Services. Keep the bucket private and expose only the objects to serve."
  type        = string
}

module "edge" {
  source = "../../"

  name   = "edge-minimal"
  origin = { s3 = { bucket_name = var.bucket_name, bucket_region = "fr-par" } }
}
