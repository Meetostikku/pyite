#!/bin/bash
# Task 2: tests for the module: the ranges it must give, and an overlap it must refuse
mkdir -p /root/cloud/tests
cat > /root/cloud/tests/address_plan.tftest.hcl <<'TF'
# Inputs for every run below; a run's own variables block changes only what it names
variables {
  cloud_block  = "10.32.0.0/12"
  regions      = ["us-east-1", "us-west-2"]
  environments = ["prod", "staging", "dev"]
  zones        = ["a", "b", "c"]
  reserved     = { datacenter = "10.0.0.0/12" }
}

run "gives_the_planned_ranges" {
  command = plan
  module {
    source = "./modules/address-plan"
  }
  assert {
    condition     = output.vpcs["us-east-1-prod"] == "10.32.0.0/16" && output.vpcs["us-west-2-prod"] == "10.40.0.0/16"
    error_message = "prod must be 10.32.0.0/16 in us-east-1 and 10.40.0.0/16 in us-west-2."
  }
  assert {
    condition     = output.subnets["us-east-1-prod"]["b"].private == "10.32.16.0/20" && output.subnets["us-east-1-prod"]["b"].public == "10.32.241.0/24"
    error_message = "zone b of prod must have 10.32.16.0/20 and 10.32.241.0/24."
  }
  assert {
    condition     = output.usable.public == 251
    error_message = "A /24 leaves 251 addresses after AWS's five."
  }
}

run "refuses_an_overlap" {
  command = plan
  module {
    source = "./modules/address-plan"
  }
  variables {
    extra = { "vpc-x" = "10.0.0.0/16" }
  }
  expect_failures = [output.vpcs]
}
TF
cd /root/cloud || exit 1
timeout -k 30 120 tofu init -input=false -no-color >/dev/null || { echo "tofu init did not finish in 120 s"; exit 1; }
timeout -k 30 120 tofu test -no-color
