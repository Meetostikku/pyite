# Testing the module: fmt, validate and tofu test

## Introduction

**Recap.** `tofu-primer` tells OpenTofu's story and introduces `tofu test`. In this series you wrote a
module (`tofu-infra-modules`), shared its state (`tofu-infra-shared-state`) and called it from two
environments (`tofu-infra-environments`).

**The problem this lab solves.** Once two environments call the same module, a change to it reaches both at
their next apply. A plan shows what a change would do, but only after someone runs it against real systems.
The team wants checks that run in seconds on any machine, before anyone applies: that the code is in one
standard layout, that it is valid, and that it computes the values it should. OpenTofu has a command for
each: `tofu fmt`, `tofu validate` and `tofu test`.

**Where the test command came from.** It is fairly young. OpenTofu's first stable release, 1.6, in January
2024, listed a testing feature among its main additions ([Linux Foundation,
2024](https://www.linuxfoundation.org/press/opentofu-announces-general-availability)). Part 2 uses mock
providers, which came later; a fold there has their date.

**Where this lab fits.** This is the last step of the series `tofu-infra`, in the module `auto-opentofu`.
After it, `tofu-troubleshooting` has tickets to solve on the same lab.

## Before you start

- `tofu-infra-environments`: prod (`live/`) and staging (`envs/staging/`) both call `modules/service`. This lab assumes that you can read that module's inputs, resources and outputs.
- What a plan shows and how it differs from an apply, from the earlier OpenTofu labs.

## Scenario

Two environments now depend on `modules/service`, and a change to it reaches both at their next apply. Before the team lets anyone change the module, it wants three checks that run in seconds on any machine, with no Domain Name System (DNS) server and no database: the files are in canonical form, every root is valid, and the module's own tests pass. You add all three, and then teach the module to refuse values that would break DNS.

| Node | Role | Address (lab local area network, LAN) |
|---|---|---|
| `ctl` | you: OpenTofu 1.13 | `eth1` `192.168.0.10/24` |
| `pg`, `ns1` | the state and the DNS server: not needed by any test in this lab | `192.168.0.30`, `192.168.0.53` |

## Concepts for this lab

### Three checks, from cheapest to richest

| Check | What it reads | What it catches | Needs |
|---|---|---|---|
| `tofu fmt -check` | the text of each file | layout that isn't canonical (indents, aligned `=`) | nothing |
| `tofu validate` | one module's code | syntax errors, unknown references, wrong types | providers installed (`tofu init`), no backend, no network |
| `tofu test` | a module and its `*.tftest.hcl` files | wrong values: a name built wrong, a default that changed | providers, or mocks of them |

`fmt` rewrites files to OpenTofu's canonical style; with `-check` it only lists the files it would change and exits non-zero, which is what a pipeline wants (OpenTofu documentation, tofu fmt). A diff that is only whitespace is noise in a review; with `fmt` enforced, every diff is a real change.

The formatter has no settings, and that is on purpose. The documentation admits that style is a matter of taste and that nobody will like every choice; the goal is that all OpenTofu code looks alike ([OpenTofu: tofu fmt](https://opentofu.org/docs/cli/commands/fmt/)).

The Go language's formatter, gofmt, makes the same bargain, and the Go team has described the gain: code that is easier to read, differences that show only real changes, and no more debates about spacing ([The Go Blog](https://go.dev/blog/gofmt)). You give up your preferences and get back the time spent arguing about them.

Validation is limited on purpose too. It looks only at the code and never contacts the state or a provider's system, which makes it safe to run automatically, even each time a file is saved ([OpenTofu: tofu validate](https://opentofu.org/docs/cli/commands/validate/)). The same limit is why it can't tell you whether a name is already taken on the server.

### tofu test

`tofu test` runs the test files in the module's directory or in `tests/`. A file holds `run` blocks, each one a plan or an apply of the module with the inputs you give, followed by `assert` blocks: a `condition` that must be true and an `error_message` for when it isn't. A run with `command = plan` never creates anything. A run with `command = apply` creates real objects, and `tofu test` destroys them at the end (OpenTofu documentation, tofu test).

```text
run "names_in_the_default_zone" {
  command = plan
  assert {
    condition     = output.fqdn == "portal.lab.example"
    error_message = "..."
  }
}
```

The two kinds of run answer different questions. A plan run asks "does the code work out the right values?" and costs seconds. An apply run asks "does the real system accept them?", and needs a system it may change, credentials for it, and a clean-up that works. Most of a module's own logic can be checked with the first kind; keep the second for what only the server can tell you.

### Mock providers

A `mock_provider "dns" {}` block in a test file replaces the real `dns` provider for that file: nothing is sent to `ns1`, and computed attributes get made-up values (a string becomes random letters, a number 0). The module's own logic, the names it builds and the values it passes, is what is left to test, which is the point of a unit test.

Know what a mock leaves out. OpenTofu can't follow a provider's own logic when it invents a value, so it goes by the value's type alone ([OpenTofu: tofu test](https://opentofu.org/docs/cli/commands/test/)). A mock will never tell you that the real server would have refused the record. A passing test with mocks means "our logic is right", not "this will work on ns1".

### Validation rules

A `validation` block inside a `variable` states what a good value is: a `condition` on `var.<name>` and an `error_message`. A plan with a bad value stops before any resource is touched (OpenTofu documentation, Input variables, Custom validation rules). A test run can **expect** that failure with `expect_failures = [var.ttl]`: the run passes only if that variable's validation fails, so the test proves the rule exists and works.

Why put the rule in the module, when a comment could say the same? A comment is read by people who look for it. A rule is met by everyone who calls the module, at the moment they make the mistake, and in words you chose. It also moves the failure to a cheaper place: before any object is touched, with nothing half-changed.

## Part 1 — Format and validate

### The idea

`versions.tf` in `live/` has been out of canonical form since the start of this series, and `envs/staging/` got a copy of it; you never had to notice. `fmt -check` notices at once, and `tofu fmt` fixes it.

<details class="deeper"><summary>Going deeper: who described the gain from a fixed format</summary>

Andrew Gerrand of the Go team described the gain from a fixed code format in 2013 ([The Go Blog](https://go.dev/blog/gofmt)).

</details>

```show
title: fmt -check, fmt, validate
text: The three commands of Task 1, with what each printed in this lab.
simplifies: "fmt -diff's output is cut to live/versions.tf; envs/staging/versions.tf, a copy of it, got the same diff. Each validate line is one root."
scene: {type: terminal, host: "root@ctl: /root/infra", prompt: "#", from: "tofu-infra-test, OpenTofu 1.13.12, Dec 21 run"}
simulate:
  - caption: "The check only reads: it lists the two files that aren't laid out the standard way and changes nothing. Exit status 3 means \"files to fix\"."
    run:
      cmd: tofu fmt -check -recursive; echo "exit $?"
      out: |
        envs/staging/versions.tf
        live/versions.tf
        exit 3
      hl: {"exit 3": bad}
  - caption: "fmt -diff rewrites both files and shows what moved: spaces only, so the two = signs line up. The meaning is the same, so no plan would change."
    run:
      cmd: tofu fmt -diff -recursive
      out: |
        live/versions.tf
        --- old/live/versions.tf
        +++ new/live/versions.tf
        @@ -1,8 +1,8 @@
         terraform {
           required_providers {
             dns = {
        -      source = "hashicorp/dns"
        -      version     = "3.6.2"
        +      source  = "hashicorp/dns"
        +      version = "3.6.2"
             }
      hl: {"+      source  = \"hashicorp/dns\"": ok, "+      version = \"3.6.2\"": ok}
  - caption: "The same check again finds nothing to fix: exit 0. A pipeline can run exactly this line and fail on anything but 0."
    run:
      cmd: tofu fmt -check -recursive; echo "exit $?"
      out: exit 0
      hl: {"exit 0": ok}
  - caption: "validate in each root reads the code and the module it calls, and checks every name and type. It needs no state, no password and no ns1."
    run:
      cmd: cd live && tofu validate && cd ../envs/staging && tofu validate
      out: |
        Success! The configuration is valid.
        Success! The configuration is valid.
      hl: {"Success! The configuration is valid.": ok}
```

**Predict.** Can a file pass `tofu fmt -check` and still fail `tofu validate`? Can it go the other way?

**Task 1.** Check, fix and validate:

```bash on:ctl
cd /root/infra
tofu fmt -check -recursive; echo "exit $?"
tofu fmt -diff -recursive
tofu fmt -check -recursive; echo "exit $?"
cd live && tofu validate && cd ../envs/staging && tofu validate
```

- `-check`: change nothing; list the files that aren't canonical and exit with 3 if there are any.
- `-recursive`: every subdirectory too (`live`, `envs/staging`, `modules/service`).
- `-diff`: rewrite the files and show what changed.

### What happened

```text
envs/staging/versions.tf
live/versions.tf
exit 3
envs/staging/versions.tf
--- old/envs/staging/versions.tf
...
live/versions.tf
--- old/live/versions.tf
+++ new/live/versions.tf
@@ -1,8 +1,8 @@
 terraform {
   required_providers {
     dns = {
-      source = "hashicorp/dns"
-      version     = "3.6.2"
+      source  = "hashicorp/dns"
+      version = "3.6.2"
     }
     local = {
       source  = "hashicorp/local"
exit 0
Success! The configuration is valid.
Success! The configuration is valid.
```

The rewrite changed only spacing; the meaning is the same, so no plan would show a change. The Predict: yes, both ways. `fmt` reads layout and doesn't know what `module.portal` is, so a misspelt reference is perfectly formatted. `validate` ignores layout, so a valid file can be badly formatted. Neither tells you whether the values are right: that is `tofu test`.

```quiz
question: "Why does tofu validate in live/ not need the PostgreSQL password?"
choices:
  - text: "validate checks only the code, with the providers installed; it reads no state and opens no backend"
    correct: true
    why: "That is why it runs anywhere, in a pipeline with no secrets."
  - text: "It reads the state from the .terraform directory instead"
    why: "There is no state in .terraform with a remote backend; validate doesn't need one."
  - text: "The password is in .pgpass, so it is read quietly"
    why: "validate never connects to the backend at all."
```

## Part 2 — Tests for the module

### The idea

Test what the module computes, in both zones: the fully qualified name, where an alias points, the default TTL (time to live), and where the inventory file goes. Mock both providers, so the tests need nothing outside `ctl`.

<details class="deeper"><summary>Going deeper: when mock providers arrived</summary>

Mocks came to OpenTofu in version 1.8.0, on July 29, 2024, with the stated aim of making tests more flexible, closer to the way other software is tested ([OpenTofu 1.8.0](https://opentofu.org/blog/opentofu-1-8-0/)).

</details>

```show
title: One test file, two plan runs
text: "tofu test on the file of Task 2: each run block plans the module once and checks its asserts."
simplifies: "The mock providers stand in for dns and local, so nothing reaches ns1 or the disk; the output is tofu test's own, split over three steps."
scene: {type: terminal, host: "root@ctl: modules/service", prompt: "#", from: "tofu-infra-test, OpenTofu 1.13.12, README run of Task 2"}
simulate:
  - caption: "tofu test finds tests/service.tftest.hcl. Run 1 plans the module as portal in the default zone, with alias www, and all three asserts hold: the name, where the alias points, the TTL of 300."
    run:
      cmd: tofu test
      out: |
        tests/service.tftest.hcl... pass
          run "names_in_the_default_zone"... pass
      hl: {"run \"names_in_the_default_zone\"... pass": ok}
  - caption: "Run 2 plans it again with staging's zone and folder, set in its own variables block. The name ends in stg.lab.example and the inventory file goes under out/staging."
    run:
      out: '  run "names_in_the_staging_zone"... pass'
      hl: {"run \"names_in_the_staging_zone\"... pass": ok}
  - caption: "Both runs pass. They were plans against mocks, so there is nothing to clean up, and the test can run anywhere, with no secrets."
    run:
      out: "Success! 2 passed, 0 failed."
      hl: {"2 passed, 0 failed": ok}
```

**Predict.** A teammate changes the module's `locals` to `fqdn = "${var.name}.${var.zone}"`. Which assertion fails, and with what value?

**Task 2.** Write the test file and run it:

```bash on:ctl
mkdir -p /root/infra/modules/service/tests && cd /root/infra/modules/service
cat > tests/service.tftest.hcl <<'TF'
# Tests for modules/service. The mock providers stand in for dns and local, so no test touches ns1 or the disk.
mock_provider "dns" {}
mock_provider "local" {}

variables {
  name      = "portal"
  addresses = ["10.20.0.10"]
  aliases   = ["www"]
}

run "names_in_the_default_zone" {
  command = plan

  assert {
    condition     = output.fqdn == "portal.lab.example"
    error_message = "The fully qualified name should be the name plus the zone, without the trailing dot."
  }

  assert {
    condition     = dns_cname_record.alias["www"].cname == "portal.lab.example."
    error_message = "An alias must point at the service's own name, with the trailing dot."
  }

  assert {
    condition     = dns_a_record_set.this.ttl == 300
    error_message = "The default TTL should be 300 seconds."
  }
}

run "names_in_the_staging_zone" {
  command = plan

  variables {
    zone          = "stg.lab.example."
    inventory_dir = "/root/infra/out/staging"
  }

  assert {
    condition     = output.fqdn == "portal.stg.lab.example"
    error_message = "In staging the name should end in stg.lab.example."
  }

  assert {
    condition     = output.inventory_file == "/root/infra/out/staging/portal.json"
    error_message = "Staging's inventory file should be written under out/staging."
  }
}
TF
tofu init -backend=false
tofu test
```

- The file-level `variables` block gives every run its inputs; a run's own `variables` block overrides them for that run.
- `output.fqdn`, `dns_a_record_set.this`: inside a test, names refer to the module under test.

### What happened

```text
tests/service.tftest.hcl... pass
  run "names_in_the_default_zone"... pass
  run "names_in_the_staging_zone"... pass

Success! 2 passed, 0 failed.
```

The Predict: the first assertion of each run fails, with `output.fqdn` now `portal.lab.example.`: the zone's trailing dot that `trimsuffix` used to remove. The alias assertion fails too. `tofu test` shows the condition, the value and your `error_message`:

```text
  run "names_in_the_default_zone"... fail

Error: Test assertion failed

  on tests/service.tftest.hcl line 15, in run "names_in_the_default_zone":
  15:     condition     = output.fqdn == "portal.lab.example"
    ├────────────────
    │ output.fqdn is "portal.lab.example."
...
  20:     condition     = dns_cname_record.alias["www"].cname == "portal.lab.example."
    ├────────────────
    │ dns_cname_record.alias["www"].cname is "portal.lab.example.."
```

Try it, run `tofu test`, and put the line back.

```quiz
question: "Why plan runs with mocks here, rather than apply runs against ns1?"
choices:
  - text: "The module's logic is all in values known at plan time, and mocks make the test fast and safe to run anywhere"
    correct: true
    why: "Apply runs would create and destroy real records; they belong in an integration test against a staging server."
  - text: "tofu test can't apply"
    why: "It can, and destroys what it made at the end; that is just more than these tests need."
  - text: "The dns provider can't be used in tests"
    why: "It can; with a real provider, a test would send real updates to ns1."
```

## Part 3 — Refusing bad values

### The idea

Some inputs would break DNS or the monitoring system without OpenTofu noticing: a name with capitals or a dot, a TTL of 5 seconds that floods `ns1` with queries. Give `name` and `ttl` validation rules, and add test runs that pass only when the bad value is refused.

```show
title: A bad TTL stops at the variable
text: "The run ttl_too_short_is_refused sets ttl = 5 and expects var.ttl to fail. First with the validation rule, then on a copy without it."
simplifies: "Two of the four runs are left out of the first output; the second is the README's run before the rules existed."
scene: {type: terminal, host: "root@ctl: modules/service", prompt: "#", from: "tofu-infra-test, OpenTofu 1.13.12, README run of Task 3"}
simulate:
  - caption: "With the rule in place, ttl = 5 fails var.ttl's check (60 to 86400 seconds) before any record is planned. That is the failure the run asked for, so the run passes."
    run:
      cmd: tofu test
      out: |
        tests/service.tftest.hcl... pass
          run "names_in_the_default_zone"... pass
          run "names_in_the_staging_zone"... pass
          run "ttl_too_short_is_refused"... pass
          run "name_with_capitals_is_refused"... pass

        Success! 4 passed, 0 failed.
      hl: {"run \"ttl_too_short_is_refused\"... pass": ok}
  - caption: "Without the rule, the plan with ttl = 5 succeeds, and that is now the failure: the run expected var.ttl to report an error and it didn't. Deleting a rule can't go unnoticed."
    run:
      cmd: tofu test    # before the validation blocks existed
      out: |2
          run "ttl_too_short_is_refused"... fail

        Error: Missing expected failure

          on tests/service.tftest.hcl line 56, in run "ttl_too_short_is_refused":
          56:   expect_failures = [var.ttl]

        The checkable object, var.ttl, was expected to report an error but did not.
      hl: {"Missing expected failure": bad}
```

**Predict.** You add the two `expect_failures` runs first, before the validation rules exist. What does `tofu test` report for them?

**Task 3.** Add the rules to `variables.tf` (edit the two blocks as shown), append the runs, and test:

```text
variable "name" {
  description = "The service's host name in the zone, such as portal"
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", var.name))
    error_message = "name must be one DNS label in lower case: letters, digits and inner dashes."
  }
}

variable "ttl" {
  description = "Time to live of every record, in seconds"
  type        = number
  default     = 300

  validation {
    condition     = var.ttl >= 60 && var.ttl <= 86400
    error_message = "ttl must be between 60 seconds and one day (86400)."
  }
}
```

```bash on:ctl
cd /root/infra/modules/service
cat >> tests/service.tftest.hcl <<'TF'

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
tofu test
```

- `can(regex(...))`: true if the regular expression matches; `regex` alone would stop with an error on a non-match.
- `^[a-z0-9]([a-z0-9-]*[a-z0-9])?$`: one label of letters, digits and dashes, not starting or ending with a dash (Request for Comments (RFC) 1035 §2.3.1, in lower case).
- `expect_failures = [var.ttl]`: this run passes only if `ttl`'s validation fails.

The label rule is older than DNS. RFC 1035 recommends this form because existing programs, such as mail and Telnet, expected names that followed the older rules for host names, and it says that following them "will result in fewer problems" ([RFC 1035 §2.3.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-2.3.1)). Those rules wanted a letter first. RFC 1123 later relaxed that to a letter or a digit ([RFC 1123 §2.1](https://www.rfc-editor.org/rfc/rfc1123.html#section-2.1)), which is why the expression here accepts both.

Capitals are a different case: DNS allows them and ignores the difference, so refusing them is this team's own choice, and it keeps one service from being written two ways.

### What happened

```text
tests/service.tftest.hcl... pass
  run "names_in_the_default_zone"... pass
  run "names_in_the_staging_zone"... pass
  run "ttl_too_short_is_refused"... pass
  run "name_with_capitals_is_refused"... pass

Success! 4 passed, 0 failed.
```

The Predict: without the rules both new runs **fail**, because the plans succeed when the test said they must not:

```text
  run "ttl_too_short_is_refused"... fail

Error: Missing expected failure

  on tests/service.tftest.hcl line 56, in run "ttl_too_short_is_refused":
  56:   expect_failures = [var.ttl]

The checkable object, var.ttl, was expected to report an error but did not.
```

That is what makes `expect_failures` worth having: it fails loudly the day someone deletes a rule. With the rules in place, a plan in `live/` with a bad value now stops before any record is touched, and the message says which rule. Staging's TTL of 60 is inside the range, so neither environment's plan changes.

```quiz
question: "Where should these four checks run, so a broken module never reaches prod?"
choices:
  - text: "On every proposed change, before review and before any apply: in the pipeline that tests the branch"
    correct: true
    why: "They need no secrets and take seconds, so they can gate every change; auto-cicd builds that pipeline."
  - text: "After the apply in prod, to confirm it worked"
    why: "By then the change is live; these checks are cheap enough to run first."
  - text: "Only when the module changes, since the roots never break it"
    why: "fmt and validate also cover the roots, which change more often than the module."
```

## Summary

- Three checks run from cheapest to richest. Formatting reads only the layout, validation reads one module's code, and tests check the values the module works out.
- You found and fixed two badly formatted files. Only spacing changed, so no plan would show a difference.
- Validation never contacts the state or a provider's system. It can run anywhere, but it can't say whether the values are right.
- A plan run asks whether the code works out the right values. An apply run creates real objects and destroys them at the end.
- Your tests used mock providers, so they needed no DNS server and no secrets. They prove the module's logic, not that the real server would accept the records.
- A validation rule on a variable stops a bad value before any resource is touched.
- You wrote runs that expect a rule to fail. They pass only while the rule exists, so deleting it can't go unnoticed.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Canonical form | the one standard layout that the formatter writes | Three checks, from cheapest to richest |
| Validation | a check of the code alone: syntax, references and types | Three checks, from cheapest to richest |
| Test file | holds the run blocks that test a module | tofu test |
| Run block | one plan or apply of the module, with the inputs you give | tofu test |
| Assertion | a condition that must be true, with a message for when it isn't | tofu test |
| Mock provider | replaces a real provider in a test, sends nothing and makes up computed values | Mock providers |
| Validation rule | states what a good value for a variable is | Validation rules |
| Expected failure | a run that passes only if the named variable's validation fails | Validation rules |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check tofu-infra-test
```

## Security lens

- `tofu fmt`, `validate` and these tests need no credentials. Run them where secrets are absent, and keep the jobs that hold the state and DNS credentials for plan and apply only.
- Validation rules are a guard rail against mistakes, not against someone who can edit the module: the module's code still needs review.
- A test that calls a real provider sends real changes. Keep real-provider tests to a staging target, never point them at prod's zone or state.

## Further consideration

1. Mocks test the module's logic, not whether `ns1` accepts the records. What would an integration test against staging check that these can't?
2. Which rule would you add next: a check that every alias differs from `name`, a limit on how many addresses a service has, or something else? What does each protect against?

## Reference

- [OpenTofu 1.8.0 announcement](https://opentofu.org/blog/opentofu-1-8-0/), July 29, 2024: provider mocking and resource overrides (Part 2)
- Andrew Gerrand, ["go fmt your code"](https://go.dev/blog/gofmt), The Go Blog, January 23, 2013: what a fixed code format buys (Concepts, Part 1)
- Linux Foundation, ["OpenTofu Announces General Availability"](https://www.linuxfoundation.org/press/opentofu-announces-general-availability), January 10, 2024: a testing feature among OpenTofu 1.6's additions (Introduction)
- [RFC 1123 §2.1](https://www.rfc-editor.org/rfc/rfc1123.html#section-2.1): a host name may start with a letter or a digit (Part 3)
- [OpenTofu documentation: tofu fmt](https://opentofu.org/docs/cli/commands/fmt/): `-check`, `-recursive`, `-diff`, exit codes (Part 1)
- [OpenTofu documentation: tofu validate](https://opentofu.org/docs/cli/commands/validate/) (Part 1)
- [OpenTofu documentation: tofu test](https://opentofu.org/docs/cli/commands/test/): test files, `run`, `assert`, `variables`, `expect_failures`, `mock_provider`, clean-up (Concepts, Parts 2 and 3)
- [OpenTofu documentation: Input variables, custom validation rules](https://opentofu.org/docs/language/values/variables/#custom-validation-rules) (Concepts, Part 3)
- [OpenTofu documentation: can](https://opentofu.org/docs/language/functions/can/) and [regex](https://opentofu.org/docs/language/functions/regex/) (Part 3)
- [RFC 1035 §2.3.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-2.3.1): preferred name syntax for labels (Part 3)
