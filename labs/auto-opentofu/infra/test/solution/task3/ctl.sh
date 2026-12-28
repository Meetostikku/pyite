# Task 3: validation rules on two inputs, and runs that prove a bad value is refused
cd /root/infra/modules/service
python3 - <<'PY'
from pathlib import Path
p = Path("variables.tf")
s = p.read_text()
if "validation" not in s:
    s = s.replace('''variable "name" {
  description = "The service's host name in the zone, such as portal"
  type        = string
}''', '''variable "name" {
  description = "The service's host name in the zone, such as portal"
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", var.name))
    error_message = "name must be one DNS label in lower case: letters, digits and inner dashes."
  }
}''')
    s = s.replace('''variable "ttl" {
  description = "Time to live of every record, in seconds"
  type        = number
  default     = 300
}''', '''variable "ttl" {
  description = "Time to live of every record, in seconds"
  type        = number
  default     = 300

  validation {
    condition     = var.ttl >= 60 && var.ttl <= 86400
    error_message = "ttl must be between 60 seconds and one day (86400)."
  }
}''')
    p.write_text(s)
PY
grep -q 'run "ttl_too_short_is_refused"' tests/service.tftest.hcl || cat >> tests/service.tftest.hcl <<'TF'

run "ttl_too_short_is_refused" {
  command = plan

  variables {
    ttl = 5
  }

  expect_failures = [var.ttl]
}

run "name_with_capitals_is_refused" {
  command = plan

  variables {
    name = "Portal"
  }

  expect_failures = [var.name]
}
TF
tofu test -no-color
