# The AWS side as code: a module, remote state and a change made in the console

## Introduction

**What it is, and the problem it solves.** Infrastructure as code describes a network in files that a tool
such as OpenTofu compares with what the cloud holds, then changes the cloud to match. The tool keeps a
**state**: a record of which real object each block of code stands for. Kept on one engineer's disk, that
record can't be shared, nothing stops two changes at once, and a change made by hand in the cloud's web
console goes unseen until someone plans again. A remote state with a lock, code split into reusable
modules, and a plan that finds hand-made changes are the answers this lab builds.

**Where it came from.** `cloud-multicloud-primer` tells how the two clouds' networks fit together;
`auto-opentofu` teaches OpenTofu itself. Why a state file exists at all is in the first fold of Concepts:
OpenTofu's early prototypes tried to do without one.

**Where OpenTofu comes from.** The tool in this lab is a fork. On September 20, 2023, the Linux Foundation announced OpenTofu as "an open and community-driven response to Terraform's recently announced license change", from the Mozilla Public License v2.0 to the Business Source License v1.1. The supporters it named include Harness, Gruntwork, Spacelift, env0 and Scalr ([Linux Foundation, *Linux Foundation Launches OpenTofu*](https://www.linuxfoundation.org/press/announcing-opentofu)).

**Where it's used today.** OpenTofu keeps a shared state in each of the three clouds' own storage: the
`s3` backend in an Amazon S3 bucket, `azurerm` in an Azure storage account, and `gcs` in a Google Cloud
Storage bucket (OpenTofu, *Backend Type: s3*; *Backend Type: azurerm*; *Backend Type: gcs*).

**Where this lab fits.** This is the third of four labs in the `cloud-multicloud-net` series, in the Cloud
area's last module. It keeps the network `cloud-multicloud-net-cloud-to-cloud` and
`cloud-multicloud-net-mtu-path` built between Amazon Web Services (AWS) and Azure, and changes only how
the AWS side's code and state are kept. After it, `cloud-multicloud-net-cloud-dns` adds names between the
clouds.

## Before you start

- `cloud-multicloud-net-mtu-path`: the series' earlier steps; this lab starts with their solutions applied, so `/root/cloud` holds `vpn-azure.tf` next to the files `ctl` started with.
- `tofu-reading-state`: what a state snapshot holds, backends, locks, moving a state into a backend, and drift. This lab uses all of it and teaches it only as far as the S3 backend needs.
- `tofu-infra-modules`: writing a module, calling it, and `moved` blocks, on Domain Name System (DNS) records.
- `tofu-infra-shared-state`: a state shared in PostgreSQL with a lock, and two applies at once.
- `cloud-multicloud-primer`, Part 7: what moto and cloudsync are, and what the lab builds by hand.

## Scenario

Kestrel Water's Amazon Web Services (AWS) side now carries two Virtual Private Network (VPN) connections: the data center's, and the two tunnels to Azure's `vnet-hub` from `cloud-multicloud-net-cloud-to-cloud`. All of it is OpenTofu in `/root/cloud` on `ctl`, and all of it has one weak spot: the state, the file that tells OpenTofu which real object each block of code is, sits on `ctl`'s disk. A second engineer, or a pipeline, can't plan against it, and nothing stops two applies at once.

The code is also one flat folder, so the next environment would be a copy of `network.tf` with new numbers in it. And last week someone fixed an incident "quickly, in the console", and nobody is sure what is different now.

Your job, in four steps: move the state into an S3 bucket on the lab's Application Programming Interface (API), with a lock; turn the Virtual Private Cloud (VPC) `vpc-app` into a module, without destroying anything; call that module a second time for a `dev` environment that has a root and a state of its own; then let a colleague make a change in the console, find it with `tofu plan`, name the resource it belongs to and take it back out.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show`, and `cloud-console`, which plays a colleague in the AWS console | `10.250.0.10` on the control network |
| `api` | the AWS side's API: moto, a mock of AWS that stores objects and moves no packets, on port 5000 (Elastic Compute Cloud (EC2), S3 and the Security Token Service, STS); cloudsync, which builds the network from what moto holds | `10.250.0.5` on the control network |
| `hub` | the transit gateway `tgw` (autonomous system, AS, 64512), route table `tgw-rt`, the AWS ends of both VPNs | `eth1` `10.255.1.1` toward `vpc-app`, tunnel addresses on `eth2` |
| `vrouter` | `vpc-app`'s VPC router; it enforces the security group `app` | `eth2` `10.255.1.0`, the attachment |
| `app1` | the virtual machine (VM) in `vpc-app`, subnet `app` `10.20.1.0/24` | `10.20.1.10` |
| `onprem1`, `lan1` | the data center, AS 65010, behind its VPN | `192.168.10.0/24` |
| `azgw`, `azvm` | Azure's hub virtual network `vnet-hub`, built by hand | `10.30.1.10` for `azvm` |
| `inet` | the Internet between the sites | |

Nothing in this lab touches a packet path on purpose: every task is a change to code and state. If a task goes wrong, the series tests **azvm reaches app1 (ping and the web page)** and **lan1 reaches app1 and azvm** in **Tests** tell you whether the network still works.

## Concepts for this lab

**What the state is for.** OpenTofu's code says what should exist; the cloud's API says what does. The **state** joins the two: for each resource address in the code, such as `aws_security_group.app`, it records the ID of the real object (`sg-…`) and every attribute it had after the last apply. A plan reads the code, reads the state, asks the API about every object in the state, and proposes the difference.

Lose the state, and OpenTofu no longer knows that the VPC exists: its next plan creates everything again. `tofu-reading-state` walks through one snapshot line by line.

<details class="deeper"><summary>Going deeper: why the state is a separate file</summary>

**Why a separate file at all?** Couldn't OpenTofu tag every object with its address and look it up in the cloud each time? Its documentation says early prototypes did just that, with no state file, and ran into problems: "not all resources support tags, and not all cloud providers support tags" ([OpenTofu, *Purpose of State*](https://opentofu.org/docs/language/state/purpose/)).

The same page lists what else the state does. It remembers the dependencies between resources, so that when you delete a block from the code, OpenTofu still knows in which order to destroy the objects. It caches every object's attributes, which is "the most optional feature" and there only for speed: asking the API about every object is too slow in a large network.

And kept remotely, it lets a whole team work from "the same state". The cost is the one this lab deals with: a file that must be stored, shared, locked and protected like the infrastructure itself.

</details>

**A remote backend, and why one person's file isn't enough.** A **backend** is where a root module's state is read and written. The default, `local`, is the file `terraform.tfstate` in the working folder. When two people each keep their own copy, each copy is right about what *it* applied and wrong about the other's: one person's plan doesn't see the other's new route, and proposes to remove it, or to create a second copy of an object that already exists.

A remote backend keeps one state where everyone who runs the code can reach it. You set it in a `backend` block inside a `terraform` block, and `tofu init` connects to it.

**The s3 backend.** OpenTofu's `s3` backend keeps the state as one object in an S3 bucket: `bucket` names the bucket, `key` the object, for example `prod/aws-side.tfstate`. A `key` per environment and per root lets one bucket hold every state the company has. The OpenTofu documentation calls Bucket Versioning on that bucket "highly recommended": every write of the state then keeps the previous one, and a bad apply or a broken migration can be read back.

The other settings in this lab point the backend at moto instead of AWS, and each one is a documented setting of the backend:

| Setting | What it does here |
|---|---|
| `region = "us-east-1"` | the bucket's region; moto answers for any region, AWS needs the right one |
| `access_key`, `secret_key` | the placeholders moto accepts; on AWS you'd leave them out and use a role or a profile, never keys in a file |
| `endpoints = { s3 = "http://api:5000" }` | send the S3 calls to the lab's API instead of AWS's |
| `use_path_style = true` | ask for `http://api:5000/kestrel-tofu-state/…` instead of the bucket name as a host name (`kestrel-tofu-state.api`), which the lab has no DNS for |
| `skip_credentials_validation` | don't check the keys with STS first |
| `skip_requesting_account_id`, `skip_metadata_api_check`, `skip_region_validation` | don't ask AWS who you are, don't look for an instance metadata service, and accept any region name |
| `skip_s3_checksum` | don't include a checksum when uploading the state |
| `use_lockfile = true` | lock the state with an object next to it in the same bucket (below) |

**Locking.** A plan or an apply that runs while another one writes the state would read half a change, or write over it. So before either one starts, OpenTofu takes the state's **lock**, and gives it back at the end.

With `use_lockfile = true`, the lock is an object of its own, created next to the state object, and the backend creates it with a conditional write (an `If-None-Match` header): S3 refuses the write if that object already exists. Whoever creates it first holds the lock; a second run gets an error that names the holder, the operation and the time.

<details class="deeper"><summary>Going deeper: waiting for a lock, and where the conditional write comes from</summary>

`-lock-timeout=30s` makes a run wait and retry that long instead of failing at once, which is what a pipeline wants. The older way, a DynamoDB table named in `dynamodb_table`, still works, and OpenTofu says it has no plans to deprecate either option.

The condition itself comes from the Hypertext Transfer Protocol (HTTP). Its specification says the If-None-Match header, with the value "*", keeps a write from changing something the client believes doesn't exist yet. It calls that a variation on the "lost update" problem, one that might arise if more than one client tries to create the first version of the same thing ([Request for Comments (RFC) 9110 §13.1.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-13.1.2)). Two applies racing to create one lock file are in that situation.

S3 is newer to it. AWS announced conditional writes on August 20, 2024, and says that with them, customers "no longer need to build any client-side consensus mechanisms to coordinate updates" ([AWS What's New, *Amazon S3 now supports conditional writes*](https://aws.amazon.com/about-aws/whats-new/2024/08/amazon-s3-conditional-writes/)).

</details>

<details class="deeper"><summary>Going deeper: the bucket that holds the state</summary>

**The bucket can't hold its own state.** The state bucket is cloud infrastructure too, so it should be code. But the code that creates the bucket can't keep its state *in* that bucket: before the first apply there is no bucket to store it in. The usual answer is a small root of its own for the bucket, with a local state (or one that is moved in later). Here that is `/root/state`.

</details>

<details class="deeper"><summary>Going deeper: moving a state with <code>tofu init</code></summary>

**Moving a state.** After you add or change a `backend` block, `tofu init` notices that the state lives somewhere new. `-migrate-state` tells it to copy the existing state into the new backend; it would ask before copying, and `-force-copy` answers yes to that question (and implies `-migrate-state`). The old local file stays behind, empty or as a backup, and is no longer read.

</details>

**Modules, inputs and outputs.** A **module** is a folder of `.tf` files. The folder you run `tofu` in is the *root* module; a `module "app" { source = "./modules/spoke-vpc" … }` block *calls* a child module.

Its **inputs** are its `variable` blocks: the caller sets each one as an argument of the `module` block, and inside the module it is `var.<name>`. Its **outputs** are its `output` blocks: what the caller may read, as `module.app.<name>`. Nothing else crosses the boundary: the root can't reach into the module's resources, only its outputs, which is what lets you change the inside later. `tofu-infra-modules` writes one from scratch.

**When a module is worth it.** OpenTofu's guide says a good module "should raise the level of abstraction": it names a concept in your architecture, here one spoke network with everything it needs. It advises against modules that are "just thin wrappers" around a single resource, and warns that overusing them makes the whole configuration harder to understand and maintain ([OpenTofu, *Creating Modules*](https://opentofu.org/docs/language/modules/develop/)). So the gain, one tested description for every environment, has a price: one more layer to read through, and a change inside the module reaches every environment that calls it.

**Addresses change; objects shouldn't.** Every resource has an address in the state. A resource `aws_vpc.app` in the root becomes `module.app.aws_vpc.this` when it moves into the module. To OpenTofu, an address that disappeared and a new one that appeared look like "destroy the old object and create a new one", which for a VPC with a VM and two VPNs behind it is an outage.

A **`moved` block** says the two addresses are the same object: `from` is the old address, `to` the new one, and the plan then moves the object in the state and changes nothing in the cloud. `tofu state mv` does the same by hand, but a `moved` block is code: it is reviewed, and it moves the state of everyone who applies it.

Why can't OpenTofu guess that it is the same object? It matches the previous state to the new code by address alone, so a rename and a replacement look identical to it. The block supplies the one fact that is missing. OpenTofu strongly recommends keeping old moved blocks in a shared module: remove one, and a user who still has the old address gets a plan to delete the object ([OpenTofu, *Refactoring*](https://opentofu.org/docs/language/modules/develop/refactoring/)).

**Drift.** **Drift** is any difference between the real objects and what the state and code say, made outside OpenTofu: a rule added in the console, a tag changed by a script, a route deleted during an incident. A normal `tofu plan` *refreshes* first: it asks the API for every object in the state and compares. If an object changed, the plan proposes to put the code back in force, usually as `~ update in-place`.

With `-detailed-exitcode`, a plan exits 0 for no changes, 1 for an error, and 2 for success with changes, which makes a nightly plan a drift alarm. The plan never changes anything by itself; `tofu apply` does.

<details class="deeper"><summary>Going deeper: <code>-refresh-only</code></summary>

**`-refresh-only`.** `tofu plan -refresh-only` does only the refresh half: it shows how the state would change to match the real objects, and proposes no change to them. `tofu apply -refresh-only` writes that into the state, after asking. It is how you *accept* a change into the state, for example an attribute your code doesn't set.

It doesn't change the code, so if the code does set the attribute, the next normal plan still proposes to put it back; to keep a console change, you change the code to match it. The old `tofu refresh` is the same as `apply -refresh-only -auto-approve`, without the question, which is why `tofu-reading-state` advises against it.

</details>

<details class="deeper"><summary>Going deeper: import, for objects made by hand</summary>

**Import.** Drift on an object OpenTofu already manages shows up in a plan. An object created entirely by hand, say a whole second security group, doesn't: it isn't in the state, so the plan never asks about it. To bring it under the code, you write a resource block for it and an **`import` block**, with `to` (the address it will have) and `id` (the cloud's ID for it, `sg-…`); the next plan lists it to be imported, and the apply records it in the state without creating anything.

The `tofu import <address> <id>` command does the same in one step, outside the code. `tofu plan -generate-config-out=<file>` can write a first draft of the resource block for you; the OpenTofu documentation marks it experimental.

</details>

<details class="deeper"><summary>What the lab simplifies</summary>

**What the lab simplifies.** moto plays AWS: it answers the EC2, S3 and STS calls the provider and the backend make, and keeps everything in memory until the lab stops. Its S3 supports the conditional writes the lock file needs, and versioning. `cloud-console` is a short Python script on `ctl` that calls the same API the console would (`AuthorizeSecurityGroupIngress`), with a description a colleague in a hurry would write.

</details>

## Part 1 — The state in a bucket, with a lock

**Why.** As long as the state is a file on `ctl`, only `ctl` can run the code safely. A shared bucket lets anyone with access plan and apply against the same state, and the lock keeps them from doing it at the same moment.

**How.** Two roots, in order:

1. `/root/state`, a new root of its own with the same provider: the bucket `kestrel-tofu-state` and its versioning. Its state stays local.
2. `/root/cloud`: a `backend "s3"` block pointing at that bucket, key `prod/aws-side.tfstate`, with `use_lockfile = true`, then `tofu init -migrate-state -force-copy` to copy the existing state up.

```show
title: One lock object, two plans
text: Step through two plans started a few seconds apart against the same state in the bucket.
simplifies: The plans' reads of the state and their refresh calls to EC2 are left out; only the lock's writes are shown. Values from the lab's run on Dec 24.
scene:
  type: ladder
  parties: [{first: "first tofu plan"}, {s3: "S3 on api:5000"}, {second: "second tofu plan"}]
simulate:
  - caption: "The first plan takes the lock: it writes prod/aws-side.tfstate.tflock with If-None-Match, so the write succeeds only if no lock object exists."
    send: [{from: first, to: s3, label: "PutObject …tflock (If-None-Match)"}]
    mark: {s3: "tflock, 217 bytes"}
  - caption: "The lock object says who holds it: an ID, the operation, root@ctl, OpenTofu 1.13.12 and the time."
    mark: {first: "holds the lock"}
  - caption: "A second plan, started while the first one refreshes, tries the same write. The object exists, so S3 refuses it."
    send: [{from: second, to: s3, label: "PutObject …tflock (If-None-Match)"}, {from: s3, to: second, label: "412 PreconditionFailed", at: 0.6}]
    mark: {second: {text: "412 PreconditionFailed", tone: bad}}
  - caption: "With -lock-timeout=0s the second plan gives up at once and prints the lock's details. The first plan finishes with No changes and removes the lock."
    send: [{from: first, to: s3, label: "removes …tfstate.tflock"}]
    mark: {first: {text: "No changes", tone: ok}, s3: null}
```

**Predict.** While one `tofu plan` runs in `/root/cloud`, what does the bucket hold besides the state? And what happens to a second `tofu plan` started at that moment with `-lock-timeout=0s`?

**Task 1.** On `ctl`, create the state bucket in its own root, then move `/root/cloud`'s state into it.

First the bucket. `/root/state` reuses `/root/cloud`'s provider file, so it talks to the same API. `-input=false` means OpenTofu never stops to ask a question (it fails instead), `-no-color` keeps the output plain, and `-auto-approve` applies without the "yes" prompt:

```bash on:ctl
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
cd /root/state && tofu init -input=false -no-color && tofu apply -auto-approve -input=false -no-color
```

Then the backend for `/root/cloud`, and the migration:

```bash on:ctl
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
cd /root/cloud && tofu init -migrate-state -force-copy -input=false -no-color
```

Look at where `/root/cloud` now keeps its state, what the bucket holds, and the state itself (`tofu state pull` downloads the current state from the backend and prints it):

```bash on:ctl
jq .backend /root/cloud/.terraform/terraform.tfstate
cd /root/cloud && ls -la terraform.tfstate*
cd /root/state && tofu state list
cd /root/cloud && tofu state pull | head -12
```

In **Tests**, run **The state bucket's objects**.

```text
{
  "type": "s3",
  "config": {
    …
    "bucket": "kestrel-tofu-state",
    …
    "key": "prod/aws-side.tfstate",
    …
    "use_lockfile": true,
    "use_path_style": true,
    …
-rw-r--r-- 1 root root     0 Dec 25 00:13 terraform.tfstate
-rw-r--r-- 1 root root 48411 Dec 25 00:13 terraform.tfstate.backup
aws_s3_bucket.state
aws_s3_bucket_versioning.state
{"version":4,"terraform_version":"1.13.12","serial":1,"lineage":"9b9a094e-0689-59bf-19e2-606f2c1755a7","outputs":{},"resources":[{"mode":"managed","type":"aws_customer_gateway","name":"azure",…
prod/aws-side.tfstate 35819 2026-12-25 00:13:20+00:00
```

Now watch the lock. Start a plan in the background, look at the bucket while it runs (the `python3` line reads the lock object), and start a second plan that won't wait for the lock:

```bash on:ctl
cd /root/cloud && (tofu plan -input=false -no-color >/tmp/p1.log 2>&1 &) ; sleep 4
/opt/pyite/venv/bin/python3 -c 'import boto3; s=boto3.client("s3", endpoint_url="http://api:5000", region_name="us-east-1", aws_access_key_id="pyite", aws_secret_access_key="pyite"); print(s.get_object(Bucket="kestrel-tofu-state", Key="prod/aws-side.tfstate.tflock")["Body"].read().decode())'
tofu plan -input=false -no-color -lock-timeout=0s
sleep 30; tail -3 /tmp/p1.log
```

```text
{"ID":"dce54ad9-9fca-d3d7-54de-8b6507a53afa","Operation":"OperationTypePlan","Info":"","Who":"root@ctl","Version":"1.13.12","Created":"2026-12-25T00:18:37.076803774Z","Path":"kestrel-tofu-state/prod/aws-side.tfstate"}

Error: Error acquiring the state lock

Error message: operation error S3: PutObject, https response error
StatusCode: 412, …
api error PreconditionFailed: At least one of the pre-conditions you
specified did not hold
Lock Info:
  ID:        dce54ad9-9fca-d3d7-54de-8b6507a53afa
  Path:      kestrel-tofu-state/prod/aws-side.tfstate
  Operation: OperationTypePlan
  Who:       root@ctl
  Version:   1.13.12
  Created:   2026-12-25 00:18:37.076803774 +0000 UTC
…
No changes. Your infrastructure matches the configuration.
```

### What happened

The backend is `s3`, and the state is one object of about 36 kB at `prod/aws-side.tfstate`. The local `terraform.tfstate` is now empty (0 bytes): `/root/cloud` no longer reads it, and the `.backup` next to it is the last local copy. `/root/state` has a local state of its own, with just the bucket and its versioning, which is the answer to the bucket that can't hold its own state.

<details class="deeper"><summary>Answer</summary>

The Predict: while the first plan runs, the bucket holds a second object, `prod/aws-side.tfstate.tflock`, a few hundred bytes of JavaScript Object Notation (JSON) that name the holder.

The second plan's write of that same object failed with Hypertext Transfer Protocol (HTTP) status 412, `PreconditionFailed`: that is the conditional write doing its job. OpenTofu turned it into "Error acquiring the state lock" and printed the holder's `Lock Info`, the same ID as in the lock object. With `-lock-timeout=30s` it would have retried for 30 seconds and then run. The first plan never noticed, and finished with no changes.

</details>

<details class="deeper"><summary>Going deeper: a lock left behind</summary>

A lock left behind by a plan that was killed stays until someone removes it. The versioned bucket keeps a trace of every lock: after Task 1 and a few plans, its version list held one version of the state and ten old versions of `prod/aws-side.tfstate.tflock`, one per run that had taken and released the lock. `tofu force-unlock <ID>` removes a stale lock, with the ID from `Lock Info`; check first that nobody is still running.

</details>

```quiz
question: "Why does the state bucket have a root of its own, /root/state, with a local state?"
choices:
  - text: "Before the first apply there is no bucket, so the code that creates the bucket can't keep its state in it"
    correct: true
    why: "The backend has to exist before tofu init can use it. A small root with a local state creates it; every other root then keeps its state there."
  - text: "The s3 backend can't hold more than one state per bucket"
    why: "One bucket holds many states, one per key: prod/aws-side.tfstate is one of them."
  - text: "Versioning only works on buckets made outside OpenTofu"
    why: "aws_s3_bucket_versioning turned it on from code, in the same root as the bucket."
```

## Part 2 — vpc-app as a module, without destroying anything

**Why.** `network.tf` describes one VPC with its subnet, security group, VM interface and route table, written out by hand. The next environment, or the next spoke, would be a copy of it with new numbers, and the copies would drift apart. A module holds the pattern once; each environment calls it with its own values.

**How.** One module, `modules/spoke-vpc`, and one call to it:

| File | Holds |
|---|---|
| `modules/spoke-vpc/main.tf` | the six resources, named for their role in any spoke (`aws_vpc.this`, `aws_security_group.vm`, …); the security group's rules and the route table's routes come from one map of peers, through `dynamic` blocks |
| `modules/spoke-vpc/variables.tf` | the inputs: names, ranges, the VM's node and address, the transit gateway, the peers. `transit_gateway_id` has `default = null`, so a caller with no transit gateway (and no peers, so no routes that need one) can leave it out |
| `modules/spoke-vpc/outputs.tf` | the outputs the root needs: `vpc_id` and `subnet_id`, for the transit gateway attachment in `transit.tf` |
| `network.tf` | `module "app"` with this environment's values, and one `moved` block per resource |

A `dynamic "ingress"` block writes one `ingress` block per element of `for_each`; inside it, `ingress.key` is the map's key (`the data center`) and `ingress.value` its value (`192.168.0.0/16`). So the descriptions come out exactly as `cloud-multicloud-net-cloud-to-cloud` wrote them by hand, "ping from the Azure vnet-hub", and the security group the module describes is the one that exists.

```show
title: Six new addresses, with and without moved blocks
text: Step through two plans of the same module code, first without the moved blocks, then with them.
simplifies: Each plan is cut to its action lines and summary; attributes and the refresh lines are left out.
scene: {type: terminal, host: "root@ctl: /root/cloud", prompt: "#", from: "cloud-multicloud-net-as-code, OpenTofu 1.13.12, hashicorp/aws 6.75.0, Dec 24"}
simulate:
  - caption: "Without moved blocks, every old address is missing from the code, so OpenTofu plans to destroy it, and to create the module's new addresses from nothing."
    run:
      cmd: tofu plan -input=false -no-color
      out: |2
          # aws_vpc.app will be destroyed
          # (because aws_vpc.app is not in configuration)
          # aws_security_group.app will be destroyed
          # aws_network_interface.app1 will be destroyed
          # module.app.aws_vpc.this will be created
          # module.app.aws_security_group.vm will be created
          # module.app.aws_network_interface.vm will be created
      hl: {"will be destroyed": bad}
  - caption: "A new VPC has a new ID, so the transit gateway's attachment and its association and propagation in tgw-rt must be replaced too: nine objects out, nine in."
    run:
      out: |2
          # aws_ec2_transit_gateway_vpc_attachment.app must be replaced
        Plan: 9 to add, 0 to change, 9 to destroy.
      hl: {"Plan: 9 to add, 0 to change, 9 to destroy.": bad}
  - caption: "Add one moved block per resource and plan again: the same six objects, each moved to its new address, with its old ID."
    run:
      cmd: tofu plan -input=false -no-color
      out: |2
          # aws_vpc.app has moved to module.app.aws_vpc.this
                id                                   = "vpc-89bc387c0e019fb9b"
          # aws_security_group.app has moved to module.app.aws_security_group.vm
                id                     = "sg-bb2075e6b4433126b"
        Plan: 0 to add, 0 to change, 0 to destroy.
      hl: {"has moved to": ok, "Plan: 0 to add, 0 to change, 0 to destroy.": ok}
  - caption: "After the apply, the state lists the six at their module addresses, and a plan finds nothing to do: exit status 0."
    run:
      cmd: tofu plan -detailed-exitcode -input=false -no-color; echo "plan exit $?"
      out: |
        No changes. Your infrastructure matches the configuration.
        plan exit 0
      hl: {"plan exit 0": ok}
```

```show
title: The network doesn't notice the refactor
text: Live, after Task 2. Run the test azvm reaches app1 (ping and the web page) while the card is active; the same echo requests and replies cross azvm's link as before, because no object in the cloud changed.
live:
  link: azvm:eth1
  filter: ICMP
  after: 2
```

**Predict.** Suppose you write the module and the call, but no `moved` blocks. What will `tofu plan` propose for `aws_vpc.app`, and what would applying it do to `app1` and both VPNs?

**Task 2.** On `ctl`, write the module, replace `network.tf` with the call and the `moved` blocks, point `transit.tf` at the module's outputs, and apply.

The module:

```bash on:ctl
mkdir -p /root/cloud/modules/spoke-vpc
cat > /root/cloud/modules/spoke-vpc/main.tf <<'TF'
# A spoke VPC with one subnet, one VM's network interface and its security group, and a route table that sends
# every peer range to the transit gateway
resource "aws_vpc" "this" {
  cidr_block = var.cidr
  tags       = { Name = var.name }
}

resource "aws_subnet" "this" {
  vpc_id     = aws_vpc.this.id
  cidr_block = var.subnet_cidr
  tags       = { Name = var.subnet_name }
}

resource "aws_security_group" "vm" {
  name   = var.subnet_name
  vpc_id = aws_vpc.this.id
  dynamic "ingress" {
    for_each = var.peers
    content {
      description = "ping from ${ingress.key}"
      from_port   = -1
      to_port     = -1
      protocol    = "icmp"
      cidr_blocks = [ingress.value]
    }
  }
  dynamic "ingress" {
    for_each = var.peers
    content {
      description = "the web service from ${ingress.key}"
      from_port   = 80
      to_port     = 80
      protocol    = "tcp"
      cidr_blocks = [ingress.value]
    }
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_network_interface" "vm" {
  subnet_id       = aws_subnet.this.id
  private_ips     = [var.vm_ip]
  security_groups = [aws_security_group.vm.id]
  tags            = { Name = var.vm_node, "pyite:node" = var.vm_node }
}

resource "aws_route_table" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "rt-${var.subnet_name}" }
  dynamic "route" {
    for_each = var.peers
    content {
      cidr_block         = route.value
      transit_gateway_id = var.transit_gateway_id
    }
  }
}

resource "aws_route_table_association" "this" {
  subnet_id      = aws_subnet.this.id
  route_table_id = aws_route_table.this.id
}
TF
cat > /root/cloud/modules/spoke-vpc/variables.tf <<'TF'
variable "name" { type = string }                 # the VPC's Name tag
variable "cidr" { type = string }
variable "subnet_name" { type = string }          # the subnet's Name tag, the security group's name
variable "subnet_cidr" { type = string }
variable "vm_node" { type = string }              # the lab node that plays the VM (tag pyite:node)
variable "vm_ip" { type = string }
variable "transit_gateway_id" {                 # null: an environment with no transit gateway (no peers)
  type    = string
  default = null
}
variable "peers" { type = map(string) }           # who may reach the VM, and is routed to the transit gateway
TF
cat > /root/cloud/modules/spoke-vpc/outputs.tf <<'TF'
output "vpc_id" { value = aws_vpc.this.id }
output "subnet_id" { value = aws_subnet.this.id }
TF
```

The call, the `moved` blocks, and the two references in `transit.tf` (the `sed` swaps `aws_vpc.app.id` for `module.app.vpc_id` and `aws_subnet.app.id` for `module.app.subnet_id`). `tofu init` runs again first, because a new `module` block has to be installed before a plan can read it:

```bash on:ctl
cat > /root/cloud/network.tf <<'TF'
# vpc-app, this environment's one spoke VPC, from the module
module "app" {
  source             = "./modules/spoke-vpc"
  name               = "vpc-app"
  cidr               = "10.20.0.0/16"
  subnet_name        = "app"
  subnet_cidr        = "10.20.1.0/24"
  vm_node            = "app1"
  vm_ip              = "10.20.1.10"
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  peers = {
    "the data center"  = "192.168.0.0/16"
    "the Azure vnet-hub" = "10.30.0.0/16"
  }
}

# The same resources as before, at their new addresses: OpenTofu moves them in its state instead of replacing them
moved {
  from = aws_vpc.app
  to   = module.app.aws_vpc.this
}
moved {
  from = aws_subnet.app
  to   = module.app.aws_subnet.this
}
moved {
  from = aws_security_group.app
  to   = module.app.aws_security_group.vm
}
moved {
  from = aws_network_interface.app1
  to   = module.app.aws_network_interface.vm
}
moved {
  from = aws_route_table.app
  to   = module.app.aws_route_table.this
}
moved {
  from = aws_route_table_association.app
  to   = module.app.aws_route_table_association.this
}
TF
sed -i 's/aws_vpc\.app\.id/module.app.vpc_id/; s/\[aws_subnet\.app\.id\]/[module.app.subnet_id]/' /root/cloud/transit.tf
cd /root/cloud && tofu init -input=false -no-color >/dev/null && tofu apply -auto-approve -input=false -no-color
```

Check the new addresses and plan once more, with `-detailed-exitcode` so the exit status says whether anything is left to do:

```bash on:ctl
cd /root/cloud && tofu state list
tofu plan -detailed-exitcode -input=false -no-color > /tmp/p0.log 2>&1; echo "plan exit $?"; tail -1 /tmp/p0.log
```

```text
aws_customer_gateway.azure
aws_customer_gateway.dc
aws_ec2_transit_gateway.tgw
…
aws_ec2_transit_gateway_vpc_attachment.app
aws_vpn_connection.azure
aws_vpn_connection.dc
module.app.aws_network_interface.vm
module.app.aws_route_table.this
module.app.aws_route_table_association.this
module.app.aws_security_group.vm
module.app.aws_subnet.this
module.app.aws_vpc.this
plan exit 0
No changes. Your infrastructure matches the configuration.
```

### What happened

The six resources now live in `module.app`, with the same IDs they had before (`vpc-89bc387c0e019fb9b`, `sg-bb2075e6b4433126b` in the run behind this workbook), and nothing in the cloud changed. Before the apply, a plan with the `moved` blocks showed each one as `has moved to`, and its summary was `Plan: 0 to add, 0 to change, 0 to destroy.` The transit gateway's resources stayed in the root; they only read `module.app.vpc_id` and `module.app.subnet_id` now.

<details class="deeper"><summary>Answer</summary>

The Predict: without the `moved` blocks, the same code planned `9 to add, 0 to change, 9 to destroy`. The six old addresses were "not in configuration", so they would be destroyed, and six new ones created. A new VPC gets a new ID, which forces the transit gateway attachment to be replaced, and with it the attachment's association and propagation in `tgw-rt`.

Applied, that plan would have deleted the VPC that `app1` and the attachment live in, and replaced the propagation that puts `10.20.0.0/16` into `tgw-rt`, the route both VPNs use to reach `app1`. The code was correct in both runs. Only the state's idea of which object is which differed.

</details>

```quiz
question: "What does a moved block change?"
choices:
  - text: "Only the address the state records for an existing object; the object in the cloud keeps its ID"
    correct: true
    why: "The plan showed each object with its old ID and 0 to add, 0 to change, 0 to destroy."
  - text: "It renames the object in the cloud to match the new address"
    why: "Addresses exist only in OpenTofu's state and code; the cloud never sees them."
  - text: "It copies the object, then deletes the old one"
    why: "That is what the plan without moved blocks proposed: 9 to add, 9 to destroy."
```

## Part 3 — A second environment, with a state of its own

**Why.** A module is worth having once a second caller exists. Kestrel wants a `dev` copy of `vpc-app` to try changes on. Where its code and state live decides what one mistake can reach. If `dev` is a second `module` block in `/root/cloud`, every plan and apply of `dev` also reads and locks prod's state, and a `tofu destroy` meant for `dev` can take both down. A root of its own, with its own `key` in the same bucket, keeps `dev`'s blast radius to `dev`'s own objects.

**How.** A new root, `/root/dev`, built from three small files:

| File | Holds |
|---|---|
| `providers.tf` | prod's provider file with one change: `region = "us-west-2"`, so `dev` is a separate set of objects in another region (the lab's cloudsync reads only `us-east-1`, so nothing in `dev` gets a router node) |
| `backend.tf` | prod's backend with one change: `key = "dev/aws-side.tfstate"`. The bucket and its region stay the same |
| `main.tf` | one call of `../cloud/modules/spoke-vpc` with `dev`'s values: `vpc-dev`, `10.21.0.0/16`, no peers and so no transit gateway (that is what Task 2's `default = null` allows) |

Two `sed` commands write the first two files from prod's: `sed 's/old/new/' file > new-file` copies a file with one substitution. `#` is used as the delimiter in the second so the `/` in the key needs no escaping.

```show
title: Two roots, one module, one bucket
text: Step through what each root holds after Task 3, and what a destroy plan in each one would reach.
simplifies: The prod root's resources are counted, not listed.
stage:
  nodes:
    prod: {at: [60, 80], kind: server, label: "/root/cloud (prod)"}
    dev: {at: [60, 280], kind: server, label: "/root/dev (dev)"}
    module: {at: [420, 180], kind: server, label: "modules/spoke-vpc"}
    s3: {at: [800, 180], kind: server, label: "kestrel-tofu-state"}
  links: [prod-module, dev-module, prod-s3, dev-s3]
tables:
  "the bucket":
    columns: [key, holds]
    rows: []
simulate:
  - caption: "Both roots call the same module: one pattern, two sets of values."
    send: [{from: prod, to: module, label: "module.app (vpc-app)"}, {from: dev, to: module, label: "module.app (vpc-dev)", at: 0.4}]
  - caption: "Each root has its own key in the same bucket, and its own lock next to it."
    send: [{from: prod, to: s3, label: "prod/aws-side.tfstate"}, {from: dev, to: s3, label: "dev/aws-side.tfstate", at: 0.4}]
    tables: {"the bucket": {set: [["prod/aws-side.tfstate", "the whole AWS side"], ["dev/aws-side.tfstate", "six resources"]]}}
  - caption: "A destroy plan in dev can reach only what dev's state holds: six objects. Prod's VPNs and transit gateway are not in it."
    ports: {dev:s3: {text: "6 to destroy", tone: warn}, prod:s3: {text: "untouched", tone: ok}}
```

**Predict.** After Task 3, how many resources will `tofu state list` show in `/root/dev`, and would a `tofu plan -destroy` there touch anything of prod's?

**Task 3.** On `ctl`, give `dev` a root of its own in `/root/dev` that calls the module in `us-west-2`, with its state at `dev/aws-side.tfstate`, and apply it.

```bash on:ctl
mkdir -p /root/dev
sed 's/region                      = "us-east-1"/region                      = "us-west-2"/' /root/cloud/providers.tf > /root/dev/providers.tf
sed 's#prod/aws-side.tfstate#dev/aws-side.tfstate#' /root/cloud/backend.tf > /root/dev/backend.tf
cat > /root/dev/main.tf <<'TF'
# dev: the same spoke VPC as prod, from the same module, with its own ranges, in us-west-2. No transit gateway and
# no peers yet, so its route table has no routes and its security group lets nothing in.
module "app" {
  source      = "../cloud/modules/spoke-vpc"
  name        = "vpc-dev"
  cidr        = "10.21.0.0/16"
  subnet_name = "dev"
  subnet_cidr = "10.21.1.0/24"
  vm_node     = "dev1"
  vm_ip       = "10.21.1.10"
  peers       = {}
}
TF
cd /root/dev && tofu init -input=false -no-color >/dev/null && tofu apply -auto-approve -input=false -no-color
```

Then read what each root holds, and what a destroy would reach in each. `tofu plan -destroy` only plans: it shows what `tofu destroy` would delete and changes nothing. `grep -E` keeps the lines that name a resource or give the summary:

```bash on:ctl
cd /root/dev && tofu state list
jq -r .backend.config.key .terraform/terraform.tfstate
tofu plan -destroy -input=false -no-color | grep -E "will be destroyed|^Plan:"
cd /root/cloud && tofu plan -destroy -input=false -no-color | grep -E "^Plan:"
```

```text
module.app.aws_network_interface.vm
module.app.aws_route_table.this
module.app.aws_route_table_association.this
module.app.aws_security_group.vm
module.app.aws_subnet.this
module.app.aws_vpc.this
dev/aws-side.tfstate
  # module.app.aws_network_interface.vm will be destroyed
  # module.app.aws_route_table.this will be destroyed
  # module.app.aws_route_table_association.this will be destroyed
  # module.app.aws_security_group.vm will be destroyed
  # module.app.aws_subnet.this will be destroyed
  # module.app.aws_vpc.this will be destroyed
Plan: 0 to add, 0 to change, 6 to destroy.
Plan: 0 to add, 0 to change, 19 to destroy.
```

### What happened

`/root/dev` holds six resources, all at `module.app` addresses, and its backend points at `dev/aws-side.tfstate`. The bucket now has two state objects side by side: `dev/aws-side.tfstate` (6812 bytes in the run behind this workbook) and `prod/aws-side.tfstate` (36106). A plan in `dev` right after the apply exits 0, with nothing to do.

<details class="deeper"><summary>Answer</summary>

The Predict: six, and no. The destroy plan in `/root/dev` lists exactly the module's six objects in `us-west-2` and stops: `6 to destroy`. The one in `/root/cloud` would take 19, every object of prod, VPNs and transit gateway included. Each root can reach only what its own state holds, so the worst a mistake in `dev` can do is to `dev`. Had `dev` been a second `module` block in `/root/cloud`, its destroy plan would have been prod's plus six, and each `dev` change would take prod's lock.

</details>

```quiz
question: "dev and prod call the same module. A colleague changes the module's security group. Which roots does the change reach, and when?"
choices:
  - text: "Both, each at its own next plan and apply: the module is shared code, the states are separate"
    correct: true
    why: "Each root reads the module when it plans. Prod changes only when someone applies in /root/cloud."
  - text: "Only the root that was applied last"
    why: "A module has no state of its own; every root that calls it sees the change in its next plan."
  - text: "Neither, until the module gets a version number"
    why: "A local source path (../cloud/modules/spoke-vpc) has no version; the next plan reads the files as they are."
```

## Part 4 — A change made in the console

**Why.** The code is only the truth if nothing changes behind it. People do: during an incident, for a vendor, "just for an hour". Each such change is invisible to everyone who reads the code, and the next apply undoes it without warning, or keeps it forever if nobody applies. A plan is the tool that notices.

**How.** A colleague opens Secure Shell (SSH) on `app1`'s security group in the console. You run `tofu plan` to see what OpenTofu would do about it, and `tofu plan -refresh-only` to see the change itself. You name the resource, by its full address, in `/root/answers/drift`, decide the change was never approved, and apply the code again.

```show
title: A rule from the console, found and taken back out
text: Step through the colleague's change, the plans that find it, and the apply that reverts it.
simplifies: Plans are cut to their key lines; the rule's empty attributes and the refresh lines are left out.
scene: {type: terminal, host: "root@ctl: /root/cloud", prompt: "#", from: "cloud-multicloud-net-as-code, OpenTofu 1.13.12, hashicorp/aws 6.75.0, Dec 24"}
simulate:
  - caption: "The colleague adds TCP 22 from anywhere to the security group app, straight through the API."
    run:
      cmd: cloud-console open-ssh
      out: "sg-bb2075e6b4433126b (app): inbound TCP 22 from 0.0.0.0/0 added in the console"
      hl: {"0.0.0.0/0": warn}
  - caption: "The plan refreshes, finds a rule the code doesn't have, and proposes to remove it: an update in place of the whole group."
    run:
      cmd: tofu plan -input=false -no-color
      out: |2
          # module.app.aws_security_group.vm will be updated in-place
          ~ resource "aws_security_group" "vm" {
              ~ ingress                = [
                  - {
                      - description      = "temp vendor access - remove after INC-5531"
                      - from_port        = 22
        Plan: 0 to add, 1 to change, 0 to destroy.
      hl: {"module.app.aws_security_group.vm will be updated in-place": warn}
  - caption: "With -detailed-exitcode the same plan says it as a number: 2, success with changes. A nightly job can alarm on that."
    run:
      cmd: tofu plan -detailed-exitcode -input=false -no-color >/dev/null 2>&1; echo "plan exit $?"
      out: plan exit 2
      hl: {"plan exit 2": warn}
  - caption: "A refresh-only plan shows the same rule as news, with a plus: what changed outside OpenTofu, and nothing it would undo."
    run:
      cmd: tofu plan -refresh-only -input=false -no-color
      out: |2
        Note: Objects have changed outside of OpenTofu
          # module.app.aws_security_group.vm has changed
                  + {
                      + description      = "temp vendor access - remove after INC-5531"
        This is a refresh-only plan, so OpenTofu will not take any actions to undo
      hl: {"has changed": info}
  - caption: "Nobody approved it, so the code wins. The apply removes the rule."
    run:
      cmd: tofu apply -auto-approve -input=false -no-color
      out: "Apply complete! Resources: 0 added, 1 changed, 0 destroyed."
      hl: {"1 changed": ok}
  - caption: "Code and cloud agree again: the next plan exits 0."
    run:
      cmd: tofu plan -detailed-exitcode -input=false -no-color >/dev/null 2>&1; echo "plan exit $?"
      out: plan exit 0
      hl: {"plan exit 0": ok}
```

**Predict.** The colleague's rule is one more inbound rule on an existing security group. Will the plan propose to update the group, to replace it, or to delete a separate rule resource? And what exit status will `tofu plan -detailed-exitcode` give?

**Task 4.** In **Tests**, run **A colleague opens SSH in the console**. Then on `ctl`, plan, write the address of the resource the plan wants to update into `/root/answers/drift`, and apply the code again.

```bash on:ctl
cd /root/cloud && tofu plan -input=false -no-color
```

Write the address from the plan's `# … will be updated in-place` line, exactly as it is printed there, in place of `<address>`, then apply:

```bash on:ctl
echo <address> > /root/answers/drift
cd /root/cloud && tofu apply -auto-approve -input=false -no-color
```

```text
  # module.app.aws_security_group.vm will be updated in-place
  ~ resource "aws_security_group" "vm" {
        id                     = "sg-bb2075e6b4433126b"
      ~ ingress                = [
          - {
              - cidr_blocks      = [
                  - "0.0.0.0/0",
                ]
              - description      = "temp vendor access - remove after INC-5531"
              - from_port        = 22
              - ipv6_cidr_blocks = []
              - prefix_list_ids  = []
              - protocol         = "tcp"
              - security_groups  = []
              - self             = false
              - to_port          = 22
            },
            # (4 unchanged elements hidden)
        ]
        name                   = "app"
        tags                   = {}
        # (8 unchanged attributes hidden)
    }

Plan: 0 to add, 1 to change, 0 to destroy.
…
module.app.aws_security_group.vm: Modifying... [id=sg-bb2075e6b4433126b]
module.app.aws_security_group.vm: Modifications complete after 0s [id=sg-bb2075e6b4433126b]

Apply complete! Resources: 0 added, 1 changed, 0 destroyed.
```

Before you apply, look at the change itself with a refresh-only plan, and at the API afterwards:

```bash on:ctl
cd /root/cloud && tofu plan -refresh-only -input=false -no-color
cloud-show sg
```

```text
Note: Objects have changed outside of OpenTofu

OpenTofu detected the following changes made outside of OpenTofu since the
last "tofu apply" which may have affected this plan:

  # module.app.aws_security_group.vm has changed
  ~ resource "aws_security_group" "vm" {
        id                     = "sg-bb2075e6b4433126b"
      ~ ingress                = [
          + {
              + cidr_blocks      = [
                  + "0.0.0.0/0",
                ]
              + description      = "temp vendor access - remove after INC-5531"
              + from_port        = 22
…
This is a refresh-only plan, so OpenTofu will not take any actions to undo
these. If you were expecting these changes then you can apply this plan to
record the updated values in the OpenTofu state without changing any remote
objects.
sg-bb2075e6b4433126b app on vpc-89bc387c0e019fb9b
  inbound  tcp 80-80 source 192.168.0.0/16, 10.30.0.0/16
  inbound  icmp -1--1 source 192.168.0.0/16, 10.30.0.0/16
  outbound all destination 0.0.0.0/0
```

### What happened

<details class="deeper"><summary>Answer</summary>

The Predict: an update in place of the group, `module.app.aws_security_group.vm`, and exit status 2. The code describes the group's rules inline, as `ingress` blocks, so the rules are attributes of one resource: a rule the code doesn't have is a change to that resource, and the plan's answer is to remove it.

Had the code used a separate resource per rule, the console's rule would belong to no resource at all, and no plan would ever mention it; that is the import case from Concepts. The plan is also the place to read the colleague's note: the description names a ticket, `INC-5531`, which is where you would check whether the change was approved.

</details>

<details class="deeper"><summary>Going deeper: the same refresh, read two ways</summary>

The two plans read the same refresh in two ways. The normal plan shows the work, a `-` on the rule, because it compares the real object with the code. The refresh-only plan shows the news, a `+` on the rule, because it compares the real object with the state, and it offers to write that into the state. Applying it would have kept SSH open and made the state agree with the console, but the code would still differ, so the next normal plan would propose the same removal.

Here the apply removed the rule. `cloud-show sg` lists the group's three rules again, and a plan with `-detailed-exitcode` exits 0. The state in the bucket now has a new version: the bucket keeps the previous one, 35819 bytes, behind the current one, 36106.

</details>

```quiz
question: "The colleague's change had been approved. What makes it permanent?"
choices:
  - text: "Adding the rule to the code (here, the module), reviewed like any other change"
    correct: true
    why: "Then the code, the state and the cloud agree, and the next plan is clean."
  - text: "tofu apply -refresh-only"
    why: "It writes the rule into the state, but the code still lacks it, so the next normal plan proposes to remove it again."
  - text: "Nothing: OpenTofu keeps changes it didn't make"
    why: "The plan proposed to remove the rule, and the apply did."
```

## The real cloud against what we built

| | AWS, as OpenTofu meets it | This lab |
|---|---|---|
| the API the provider and the backend call | EC2, S3 and STS at AWS's regional endpoints, signed with real credentials | moto on `api:5000`, one endpoint for all three, placeholder keys and the `skip_` settings |
| the state bucket | an S3 bucket with versioning, usually its own account or at least its own bucket policy, encryption and access logging | `kestrel-tofu-state` in moto, versioning on, no policy, kept in memory until the lab stops |
| the lock | `use_lockfile`: a lock object next to the state, created with a conditional write; or a DynamoDB table | the same lock object, in moto's S3 |
| a change "in the console" | a person in the AWS Management Console, or a script with the AWS command-line interface (CLI); both call `AuthorizeSecurityGroupIngress` | `cloud-console open-ssh` calls the same API action with boto3 |
| who notices drift | whoever runs the next plan, unless a scheduled `tofu plan -detailed-exitcode` or AWS Config watches | you, with `tofu plan` |
| what the security group does | enforced by AWS's network on the instance's interface | enforced by `vrouter`, from what cloudsync reads in moto (`sg.py`) |

### State and drift on the three clouds

| | AWS | Azure | Google Cloud |
|---|---|---|---|
| OpenTofu backend | `s3`: the state is an object in a bucket, at `key` | `azurerm`: the state is a blob, named by `key`, in a container (`container_name`) of a storage account (`storage_account_name`) | `gcs`: the state is an object under `prefix` in a bucket that must already exist |
| locking | `use_lockfile = true` (a lock object next to the state), or a DynamoDB table in `dynamodb_table` | built in: the backend locks with Azure Blob Storage's own capabilities | built in: the backend supports state locking |
| keeping old states | S3 Versioning, which the OpenTofu docs call highly recommended | blob versioning and soft delete on the container, recommended in the OpenTofu docs | Object Versioning, highly recommended in the OpenTofu docs |
| the provider's own drift check | CloudFormation drift detection, for resources in CloudFormation stacks only (not for what OpenTofu manages) | the Resource Manager what-if operation previews what a template deployment would change; no feature is named drift | no drift feature found in the Infrastructure Manager overview, the service that runs Terraform configurations for you |
| a record of who changed what | AWS Config: a configuration item each time a recorded resource changes | the Activity Log: control-plane operations, kept for 90 days | Admin Activity audit logs for API calls that change configuration; Cloud Asset Inventory keeps 35 days of create, update and delete history |

## Summary

- The state joins the code to the real objects: for each resource address it records the object's ID and its attributes after the last apply.
- You moved the state from one machine's disk into a bucket, where everyone who runs the code reads and writes the same one, and turned on versioning so that an older state can be read back.
- A lock keeps two runs from working on one state at once. Here it is an object next to the state, and a second plan that found it there was refused.
- The bucket can't hold the state of the code that creates it, so it has a small root of its own with a local state.
- You turned the VPC into a module. With moved blocks the plan changed six addresses and no object in the cloud; without them the same code planned nine to add and nine to destroy.
- The second environment calls the same module from a root and a state of its own, so a destroy plan there reached its six objects and none of prod's.
- A plan compares the real objects with the code, so it found the rule a colleague added in the console, and the next apply removed it. To keep such a change, you put it in the code.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| State | OpenTofu's record of which real object each resource address is, with its attributes after the last apply | Concepts for this lab |
| Backend | where a root module's state is read and written | Concepts for this lab |
| State lock | what a plan or apply takes before it starts and gives back at the end, so that no other run works on the state | Concepts for this lab |
| Conditional write | a write that S3 refuses if the object already exists | Concepts for this lab |
| Root module | the folder you run OpenTofu in | Concepts for this lab |
| Module | a folder of OpenTofu files, called with inputs and read through its outputs | Concepts for this lab |
| Moved block | says that an old and a new address are the same object | Concepts for this lab |
| Drift | any difference between the real objects and what the state and code say, made outside OpenTofu | Concepts for this lab |
| Refresh-only plan | shows how the state would change to match the real objects, and proposes no change to them | Concepts for this lab |
| Import block | brings an object made by hand under the code, by its address and its ID | Concepts for this lab |

## Verify

```console
labctl check cloud-multicloud-net-as-code
```

## Security lens

- **The state is a secret.** It holds every attribute of every resource, including anything sensitive a resource returns, in plain JSON. The bucket that holds it needs the tightest policy in the account: readable and writable by the pipeline and a few people, encrypted, with access logged. `tofu-reading-state` shows OpenTofu's own state encryption.
- **No keys in the backend block.** The lab writes `access_key` and `secret_key` into `backend.tf` because moto accepts any placeholder. On AWS, credentials come from the environment, a profile or a role, and a key committed to Git is a key leaked.
- **Drift is a security event until proven otherwise.** The colleague's rule opened SSH to `0.0.0.0/0` on a VM that the Internet can't reach today. An internet gateway and one route would expose it. A scheduled plan with `-detailed-exitcode`, or AWS Config, turns "someone noticed eventually" into an alert.
- **Revert by default, keep by decision.** `tofu apply` after drift puts the code back in force. If the change was an approved fix, it belongs in the code, reviewed like any other change; a change that lives only in the console is undone the next time anyone applies.
- **Versioning is your undo.** A bad migration or a state written by the wrong root can be read back from the bucket's previous object version. Without versioning, the only copy of what OpenTofu knew is gone.

## Further consideration

1. `dev` got a root of its own. A colleague proposes a second `module` block in `/root/cloud` instead, "one apply for everything". What would one bad apply, or one `tofu destroy`, reach in each layout, and who could run it? (`tofu-infra-environments` tries workspaces first, then gives prod a root and a state of its own.)
2. The colleague's rule had a ticket number in its description. If the change had been approved, how would you write it into the module without opening SSH for every future caller of `spoke-vpc`?
3. A whole security group made in the console never shows up in a plan. Write the `import` block that would bring one under the code, and say which input of the module it would need.
4. Two people run `tofu apply` at the same moment against the bucket. Describe what each one sees, in order, and what `-lock-timeout=30s` changes for the second one.

## Reference

- [OpenTofu, *Purpose of State*](https://opentofu.org/docs/language/state/purpose/): why not tags, dependencies, the attribute cache, one state for a team (Introduction, Concepts)
- [RFC 9110 §13.1.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-13.1.2) (R. Fielding, M. Nottingham, J. Reschke, eds., *HTTP Semantics*, June 2022): If-None-Match and the "lost update" problem (Concepts)
- [AWS What's New, *Amazon S3 now supports conditional writes*](https://aws.amazon.com/about-aws/whats-new/2024/08/amazon-s3-conditional-writes/) (August 20, 2024): conditional writes, no client-side consensus needed (Concepts)
- [Linux Foundation, *Linux Foundation Launches OpenTofu: A New Open Source Alternative to Terraform*](https://www.linuxfoundation.org/press/announcing-opentofu) (September 20, 2023): why OpenTofu was created, the license change, supporters (Introduction)
- [OpenTofu, *Backend Type: s3*](https://opentofu.org/docs/language/settings/backends/s3/): `bucket`, `key`, `use_lockfile` and its conditional writes, `dynamodb_table`, `endpoints`, `use_path_style`, the `skip_` settings, Bucket Versioning recommended (Introduction, Concepts, Part 1, comparison)
- [OpenTofu, *Backend Type: azurerm*](https://opentofu.org/docs/language/settings/backends/azurerm/): a blob in a container of a storage account, native locking, versioning and soft delete recommended (Introduction, comparison)
- [OpenTofu, *Backend Type: gcs*](https://opentofu.org/docs/language/settings/backends/gcs/): an object under a prefix in an existing bucket, state locking, Object Versioning recommended (Introduction, comparison)
- [OpenTofu, *Command: init*](https://opentofu.org/docs/cli/commands/init/): `-migrate-state` and `-force-copy` (Concepts, Part 1)
- [OpenTofu, *Command: plan*](https://opentofu.org/docs/cli/commands/plan/): `-detailed-exitcode`, `-refresh-only`, `-refresh=false`, `-lock-timeout`, `-input=false`, `-destroy` (Concepts, Parts 3–4)
- [OpenTofu, *Command: refresh*](https://opentofu.org/docs/cli/commands/refresh/): the same as `apply -refresh-only -auto-approve`; changes the state, not the remote objects (Concepts)
- [OpenTofu, *Creating Modules*](https://opentofu.org/docs/language/modules/develop/): what a good module is, no thin wrappers, moderation (Concepts)
- [OpenTofu, *Refactoring*](https://opentofu.org/docs/language/modules/develop/refactoring/): `moved` blocks with `from` and `to`; without one, a new address reads as destroy and create (Concepts, Part 2)
- [OpenTofu, *Import*](https://opentofu.org/docs/language/import/) and [*Generating configuration*](https://opentofu.org/docs/language/import/generating-configuration/): `import` blocks, `to` and `id`, `-generate-config-out` (Concepts, Further consideration)
- [OpenTofu, *Command: state list*](https://opentofu.org/docs/cli/commands/state/list/), [*state pull*](https://opentofu.org/docs/cli/commands/state/pull/), [*state show*](https://opentofu.org/docs/cli/commands/state/show/) (Parts 1–3)
- [AWS, *How S3 Versioning works*](https://docs.aws.amazon.com/AmazonS3/latest/userguide/Versioning.html): several variants of an object in one bucket, off by default (Part 1, comparison)
- [AWS CloudFormation, *Detect unmanaged configuration changes to stacks and resources with drift detection*](https://docs.aws.amazon.com/AWSCloudFormation/latest/UserGuide/using-cfn-stack-drift.html): drift for stack resources (comparison)
- [AWS Config, *How AWS Config works*](https://docs.aws.amazon.com/config/latest/developerguide/how-does-config-work.html): configuration items on each change (comparison, Security lens)
- [Microsoft Learn, *ARM template deployment what-if operation*](https://learn.microsoft.com/en-us/azure/azure-resource-manager/templates/deploy-what-if) and [*Azure Monitor activity log*](https://learn.microsoft.com/en-us/azure/azure-monitor/platform/activity-log) (comparison)
- [Microsoft Learn, *Blob versioning*](https://learn.microsoft.com/en-us/azure/storage/blobs/versioning-overview) (comparison)
- [Google Cloud, *Infrastructure Manager overview*](https://docs.cloud.google.com/infrastructure-manager/docs/overview), [*Cloud Audit Logs*](https://docs.cloud.google.com/logging/docs/audit), [*Cloud Asset Inventory overview*](https://docs.cloud.google.com/asset-inventory/docs/overview), [*Object Versioning*](https://docs.cloud.google.com/storage/docs/object-versioning) (comparison)
