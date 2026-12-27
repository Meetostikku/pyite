# The OpenTofu providers pyite/auto carries in its filesystem mirror (/opt/pyite/tofu-mirror), one version each.
# images/auto/Dockerfile mirrors exactly what .terraform.lock.hcl beside this file lists; the image's offline check
# runs `tofu init` and `tofu validate` here with no network, so the mirror alone must satisfy it.
# Change a version: edit it here, regenerate the lock (images/auto/Dockerfile says how), rebuild, regenerate lock.txt.
terraform {
  required_providers {
    aws = {   # Cloud networking: the AWS provider, pointed at moto on a lab's api node; 6.75.0 passed trial T10 (Dec 23)
      source  = "hashicorp/aws"
      version = "6.75.0"
    }
    dns = {
      source  = "hashicorp/dns"
      version = "3.6.2"
    }
    local = {
      source  = "hashicorp/local"
      version = "2.9.1"
    }
    netbox = {
      source  = "e-breuninger/netbox"
      version = "6.0.1"
    }
  }
}
