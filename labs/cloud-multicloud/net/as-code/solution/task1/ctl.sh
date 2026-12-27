#!/bin/bash
# Task 1: a bucket for OpenTofu's state (its own small root, /root/state), then the AWS side's state moved into it:
# an s3 backend pointed at the lab's API, with S3's own lock file
mkdir -p /root/state
cp /root/cloud/providers.tf /root/state/providers.tf
cat > /root/state/bucket.tf <<'TF'
# The bucket that holds every environment's state, with versioning so an older state can be read back
resource "aws_s3_bucket" "state" {
  bucket = "kestrel-tofu-state"
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration {
    status = "Enabled"
  }
}
TF
cd /root/state && timeout -k 30 120 tofu init -input=false -no-color && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color
cat > /root/cloud/backend.tf <<'TF'
# Where this environment's state lives: one object in the state bucket, on the lab's API (S3 in moto). The lock
# file sits next to it while a plan or an apply runs.
terraform {
  backend "s3" {
    bucket                      = "kestrel-tofu-state"
    key                         = "prod/aws-side.tfstate"
    region                      = "us-east-1"
    access_key                  = "pyite"
    secret_key                  = "pyite"
    endpoints                   = { s3 = "http://api:5000" }
    use_path_style              = true
    skip_credentials_validation = true
    skip_requesting_account_id  = true
    skip_region_validation      = true
    skip_metadata_api_check     = true
    skip_s3_checksum            = true
    use_lockfile                = true
  }
}
TF
cd /root/cloud && timeout -k 30 120 tofu init -migrate-state -force-copy -input=false -no-color
