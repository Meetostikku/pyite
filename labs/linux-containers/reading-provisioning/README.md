# Building hosts the same way every time: cloud-init and kickstart

## Introduction

**The problem: building many hosts the same way.** Picture a team that needs twenty new web servers by Friday. Someone could install each one by hand from a wiki page, but by the twentieth server the wiki and the servers would disagree. Instead, the team writes down once what a web server is: its users, keys, packages, files and first commands. Then a tool applies that description to every new machine as it starts.

Linux has two places to apply such a description:

- **At first boot of a ready-made image.** Cloud and virtual machine images ship already installed. **cloud-init** runs on the first boot, reads the description that came with the new instance, and applies it.
- **During installation.** On bare metal, or when you install from an installer image, an **answer file** answers the installer's questions: **kickstart** on Red Hat Enterprise Linux (RHEL) and Fedora, **preseed** on Debian, **autoinstall** on Ubuntu.

After either path, a configuration management tool such as Ansible keeps the host in shape for the rest of its life.

```mermaid
flowchart TD
  D["the description<br/>(in version control)"] --> I["installer + answer file<br/>kickstart, preseed, autoinstall"]
  D --> C["cloud image + user-data<br/>cloud-init at first boot"]
  I --> H["a configured host"]
  C --> H
  H --> A["Ansible keeps it<br/>in the described state"]
```

**Where the idea came from.** It is an older problem than the cloud. In 1998 Steve Traugott and Joel Huddleston described how they ran financial trading floors, where a typical site had 300 to 1,000 machines. Their way to cope was to stop thinking about single hosts and treat the whole site as one large "virtual machine", their words. Its setup lived in version control, and a central "gold server" was the only place where anyone made a change ([Traugott and Huddleston](http://www.infrastructures.org/papers/bootstrap/bootstrap.html)). The tools have changed since. The idea in this lesson is the same: change the description, not the host.

**Where this lesson fits.** `containers-primer` told how containers and virtual machines came about, and `containers-reading-vms` how a virtual machine is built and started from a cloud image. This reading is about what happens inside such a new host on its first boot, or while it is installed. It is the last reading of the Containers and virtual machines module, before `containers-troubleshooting`.

## Before you start

Read these first:

- `containers-reading-vms`: virtual machines, cloud images and `virt-install --cloud-init`, which this lesson explains from the inside.
- `systemd-reading-boot`: the boot from firmware to `default.target`. cloud-init's stages are systemd services in that boot.
- `users-accounts-passwd-shadow` and `hardening-ssh-keys` (optional): the accounts and the Secure Shell (SSH) keys that a first boot creates.
- Reading a YAML (YAML Ain't Markup Language) file: keys, lists and indentation.

This lesson is a reading, not a lab. cloud-init runs while a virtual machine boots its own kernel for the first time, and an installer runs on a whole machine. PYITE's lab nodes are containers that share one kernel and never boot (`containers-primer`), so there is no first boot to watch. Every command below is shown and explained, not run. Each comes from the cloud-init, pykickstart, Anaconda, Debian or Ubuntu documentation listed under Reference.

## Concepts for this lesson

- **Provisioning**: taking a new machine from a blank or generic state to a configured host.
- **Snowflake server**: a server built and changed by hand until it is unique and nobody can rebuild it.
- **Golden image**: a disk image prepared once with most of the configuration already inside, then copied for each new host.
- **Instance**: one running virtual machine started from an image. The cloud gives each one an **instance ID**.
- **cloud-init**: the program on most cloud images that configures an instance at boot from data it is given.
- **Datasource**: where cloud-init reads its data: a cloud's metadata service, a small seed disk, and over 30 other sources.
- **Meta-data**: facts about the instance, such as its instance ID and host name.
- **User-data**: the configuration you write for the instance. Its most common format is **cloud-config**, a YAML file that starts with `#cloud-config`.
- **Module**: one piece of cloud-init that handles one job, such as creating users or installing packages.
- **Answer file**: a file that answers an installer's questions in advance: kickstart, preseed or autoinstall.

## Snowflakes, golden images and first-boot configuration

**The plain idea.** A server set up by hand collects a little change here and a little fix there. After a year it is unique. Martin Fowler named such a machine a **snowflake server**: hard to rebuild after a disk failure, hard to copy for a test system, and risky to change, because nobody knows which settings matter. The cure is to write the setup down in files kept in version control, so any host can be rebuilt from them.

The rule behind the rest of this lesson is: change the description, not the host. It is older than the cloud (see the Introduction).

Think of a bakery. A snowflake is a cake that a baker improvised; it may be lovely, but nobody can bake it again. A recipe makes every cake the same. Where the analogy stops: a cake is eaten once, while a server keeps running and keeps changing. So a recipe isn't enough on its own; something has to keep checking the server against it.

**Two ways to apply the recipe.** There are two main ways to bake a host:

- **Golden image**: prepare one machine, install everything, then capture its disk as an image and copy it. Each copy boots fast because the work is already done. The cost is that every change means building and testing a new image, and anything unique to the machine, such as its SSH host keys or its host name, must not stay in the copy.
- **Configure at first boot**: start from a generic image published by the distribution and let cloud-init apply the description at first boot. The image stays generic and the description is a small text file. The cost is a slower first boot, since packages download and install while it runs.

You can mix the two: a lightly customized image for what is slow to install, and first-boot configuration for what differs per host. Tools such as Packer, which describes itself as a tool for "creating identical machine images for multiple platforms from a single source configuration", build the image half.

**Phoenixes and immutable servers.** Two ideas from Martin Fowler's site take the recipe further.

- **A phoenix server** is regularly destroyed and rebuilt from its description, like the bird that rises from its ashes. The aim is to prevent **configuration drift**, the small unrecorded changes that turn a server into a snowflake. A tool that re-applies settings corrects only the settings it was told about. A rebuild gets rid of everything else too. Martin Fowler credits the name to his colleague Kornelis Sietsma ([PhoenixServer](https://martinfowler.com/bliki/PhoenixServer.html)).
- **An immutable server** is never changed after it starts. To update it, you build a new image, start new servers and delete the old ones. Kief Morris gives the reason: any change to a running system is a risk, and a change you test in an image is the same change everywhere ([ImmutableServer](https://martinfowler.com/bliki/ImmutableServer.html)).

Both have a condition, which is the lesson's own reasoning: nothing you want to keep may live only on the server. Databases, uploads and logs have to be stored elsewhere. That is easy for a web server and hard for a database server, so many teams do this for some machines and not for others.

<details class="deeper"><summary>Going deeper: why the same steps can give different servers</summary>

Suppose two servers get the same ten changes over a year. Are they the same? Steve Traugott and Lance Brown argued in 2002 that the least costly way to be sure is to give both the same changes in the same order ([Traugott and Brown](http://www.infrastructures.org/papers/turing/turing.html)). A host changes itself: a package you install today may replace the very tool or library that runs tomorrow's change. So the result depends on the path, not only on the list.

They sort sites into three kinds:

- **Divergent**: the live hosts drift away from the description.
- **Convergent**: a tool moves hosts back toward the description. The description covers only part of each host, so hosts come close without being identical.
- **Congruent**: hosts stay in full compliance with a complete description. The paper's recipe is to describe the disk by the procedure that builds it: the initial bare-metal build, then every change in order.

In this lesson's own reasoning, a golden image gives you the third kind on the day a host starts, because every host is a copy of one result. First-boot configuration is a little weaker. It runs the same steps, but it may download newer package versions on Friday than it did on Monday. If that matters, name exact versions or put the software in the image.

</details>

**Where Ansible takes over.** cloud-init is a first-boot tool: by design it applies most of its configuration once per instance. Changes after that, such as a new package version or a new user six months later, belong to configuration management.

Ansible is agentless: it logs in over SSH with existing credentials and brings the host to the state its playbook describes, changing nothing when the host already matches. cloud-init's job then is often just to create the account and key that Ansible logs in with. Its own example "Configure instance to be managed by Ansible" does exactly that. The Automation area teaches the rest, starting in `auto-iac-inventory`.

```quiz
question: "A team builds a golden image from a configured server and launches 50 copies. What must they make sure the copies don't share?"
choices:
  - text: "The installed packages"
    why: "Sharing packages is the point of a golden image: every copy should have the same software."
  - text: "Anything unique to one machine, such as its SSH host keys and its host name"
    correct: true
    why: "Copies that keep the original's host keys all look like the same server to SSH clients. cloud-init deletes and regenerates host keys on a new instance for this reason."
  - text: "The kernel"
    why: "Every copy of an image runs the same kernel; that is expected and harmless."
```

## Where cloud-init's data comes from

**The plain idea.** When a new instance boots, cloud-init asks one question first: where am I, and who has my instructions? A program called `ds-identify` looks at the platform early in boot. If it finds no known platform, it turns cloud-init off for that boot. If it finds one, cloud-init uses that platform's **datasource** to read two things: meta-data (facts about this instance) and user-data (what you asked for).

It is like a new employee's first morning. The front desk hands over a badge with a name and a staff number (meta-data) and a folder of instructions from the manager (user-data). Where the analogy stops: the front desk here is either a web service or a small disk, and cloud-init reads it without any login at all, so anything in the folder is visible to more than its owner (see "Keeping secrets out of user-data" below).

**A cloud's metadata service.** On a cloud, the datasource is a web service at a fixed **link-local** address, an address that only works on the local link. On Amazon Web Services (AWS) Elastic Compute Cloud (EC2), cloud-init's documentation calls it a "magic" IP (Internet Protocol) address, typically `169.254.169.254`. Its EC2 datasource searches `http://169.254.169.254` first and waits up to 120 seconds for an answer by default (`max_wait`). AWS's newer Instance Metadata Service Version 2 (IMDSv2) adds a session token, which matters for security.

**Why such an odd address?** This is the lesson's own reasoning, built on one fact from the standard. The new instance knows nothing yet: no name server, no host names, no settings. It needs an address that is the same for everyone and can be built into the image.

The range 169.254.0.0/16 is reserved for talking to devices on the same link and isn't meant to be routed any further ([RFC 3927](https://www.rfc-editor.org/rfc/rfc3927.html)). So every instance can use the same address, each one gets its own answer, and no name lookup is needed.

The convenience has a price, again in the lesson's own reasoning. The service can't ask the instance to prove who it is, because the instance has nothing to prove it with. The section on secrets returns to this.

```show
title: An instance asks its metadata service for its instructions
text: "Step through the requests a program on an EC2 instance sends to the Instance Metadata Service (IMDS), as AWS documents them, ending with the user-data cloud-init reads."
simplifies: "Requests and answers from AWS's IMDS examples; long answers are cut to their first items, and the SSH key is shortened. The user-data path is the one cloud-init's EC2 page lists."
scene:
  type: ladder
  from: "AWS EC2 User Guide, IMDSv2 examples; cloud-init docs, EC2 datasource"
  parties: [{prog: program on instance}, {imds: "IMDS 169.254.169.254"}]
simulate:
  - caption: "The instance is set to require IMDSv2. A plain GET with no token is refused: AWS answers 401 Unauthorized."
    send:
      - {from: prog, to: imds, label: "GET /latest/meta-data/"}
      - {from: imds, to: prog, label: "401 Unauthorized"}
    mark: {prog: {text: no token, tone: warn}}
  - caption: "So the program first opens a session with a PUT, asking for a token that lives 21,600 seconds (six hours, the maximum). The reply's IP hop limit is 1 by default, one network hop; AWS notes containers on the instance may need more."
    send:
      - {from: prog, to: imds, label: "PUT /latest/api/token", pdu: {proto: HTTP PUT, Header: "X-aws-ec2-metadata-token-ttl-seconds", TTL: "21600"}}
      - {from: imds, to: prog, label: "a session token"}
  - caption: "With the token in a header, the same GET now works: the list of meta-data items, including instance-id, local-hostname and public-keys/."
    send:
      - {from: prog, to: imds, label: "GET /latest/meta-data/ + token", pdu: {proto: HTTP GET, Header: "X-aws-ec2-metadata-token", Value: "(the token)"}}
      - {from: imds, to: prog, label: "ami-id, instance-id, … public-keys/"}
  - caption: "Every later GET carries the token too. The key pair chosen at launch comes back in OpenSSH format. cloud-init puts keys like this into the default user's authorized_keys."
    send:
      - {from: prog, to: imds, label: "GET …/public-keys/0/openssh-key + token"}
      - {from: imds, to: prog, label: "ssh-rsa MIIC… my-public-key"}
    mark: {prog: {text: SSH key, tone: info}}
  - caption: "Last, the user-data: cloud-init's EC2 page gives its path as /2009-04-04/user-data, the oldest version it supports. What comes back is exactly what was given at launch, here a #cloud-config file."
    send:
      - {from: prog, to: imds, label: "GET /2009-04-04/user-data + token"}
      - {from: imds, to: prog, label: "#cloud-config …"}
    mark: {prog: {text: has its user-data, tone: ok}}
```

**A NoCloud seed.** Without a cloud, for example on a virtual machine on your own laptop, the **NoCloud** datasource reads the same two files from somewhere local. The usual place is a small disk whose volume label is `CIDATA` (vfat or ISO 9660, the CD image format) with two files in its root. `meta-data` must contain an `instance-id`; `user-data` holds your configuration. `vendor-data` and `network-config` are optional.

NoCloud can also fetch the files from a web or File Transfer Protocol (FTP) server named on the kernel command line, as in `ds=nocloud;s=https://10.42.42.42/configs/`. The NoCloud page warns that in GRUB, the boot loader, an unescaped semicolon ends the statement.

A `meta-data` file can be two lines, as in the NoCloud page's own example:

```text
instance-id: iid-local01
local-hostname: cloudimg
```

You build the seed disk on the machine that will start the virtual machine, with the command from the NoCloud page:

```text
genisoimage -output seed.iso -volid cidata -joliet -rock user-data meta-data
```

| Part | What it means |
|---|---|
| `genisoimage` | builds an ISO 9660 disk image from files |
| `-output seed.iso` | the image file to write |
| `-volid cidata` | the volume label NoCloud looks for |
| `-joliet -rock` | add Joliet directory records and Rock Ridge records, which describe the files beyond plain ISO 9660 names |
| `user-data meta-data` | the two files to put in the image's root |

You attach `seed.iso` to the virtual machine as a second disk. `virt-install --cloud-init`, from `containers-reading-vms`, builds a disk like this for you.

```quiz
question: "You boot a cloud image on your laptop with no seed disk and no cloud. What do you expect from cloud-init?"
choices:
  - text: "It waits forever for the metadata service"
    why: "ds-identify runs first and finds no platform, so cloud-init isn't even enabled for this boot."
  - text: "ds-identify finds no platform, and cloud-init stays off for this boot"
    correct: true
    why: "That is ds-identify's job: turn cloud-init off when no platform is found and on when one is. Without data, nothing gets configured, so you may be unable to log in."
  - text: "It applies a default user-data file shipped in the image"
    why: "An image ships cloud-init's own settings, not your user-data; the instructions must come from a datasource."
```

## cloud-init's boot stages

**The plain idea.** cloud-init doesn't run as one program at one moment. It runs in five stages spread across the boot, because some jobs must happen before the network starts, some need the network, and some should wait until everything else is ready. Each stage after the first is a systemd service, and each runs its own list of modules, set in `/etc/cloud/cloud.cfg`.

Think of moving into a new flat. The locks get changed before anyone moves in, the furniture arrives once the road is open, and the pictures go up last. Where the analogy stops: cloud-init's order is fixed by its configuration file, not by judgment, and a module listed in the wrong stage simply runs at the wrong time.

**Why the first part must hold up the network.** An image may contain network settings from the machine it was captured on. If the network came up with those, the new server could announce itself under the old host name, and cloud-init would have to restart network devices that are already in use.

So the Local stage blocks the network until the right settings are written. When the platform offers none, cloud-init falls back to the equivalent of Dynamic Host Configuration Protocol (DHCP) on eth0, which its documentation calls historically the most popular way ([Boot stages](https://docs.cloud-init.io/en/latest/explanation/boot.html)).

This paragraph is the lesson's own reasoning. The later stages show the opposite choice. Everything that waits makes the boot slower, so only the work that others depend on is allowed to block. Installing packages can take minutes, and nobody needs it finished before they log in.

```show
title: cloud-init's five stages, and what each runs
text: "Step through one first boot, stage by stage: which systemd unit runs, what it holds back, and the modules it runs, in the order of the stock cloud.cfg."
simplifies: "Four modules at most per stage, from the stock module lists; others (seed_random, growpart, mounts, set_passwords, ntp, chef and more) are left out. Units are shown without .service."
scene:
  type: lanes
  from: "cloud-init docs, Boot stages; cloud-init config/cloud.cfg.tmpl module lists"
  lanes: [{unit: systemd unit}, {holds: holds back}, {r1: does or runs}, {r2: then}, {r3: then}, {r4: then}]
  slots: [{detect: Detect}, {local: Local}, {network: Network}, {config: Config}, {final: Final}]
  items:
    - {id: d-unit, lane: unit, at: detect, text: ds-identify}
    - {id: d-r1, lane: r1, at: detect, text: identify the platform}
    - {id: l-unit, lane: unit, at: local, text: cloud-init-local}
    - {id: l-holds, lane: holds, at: local, text: network bring-up}
    - {id: l-r1, lane: r1, at: local, text: find local datasource}
    - {id: l-r2, lane: r2, at: local, text: write network config}
    - {id: n-unit, lane: unit, at: network, text: cloud-init-network}
    - {id: n-holds, lane: holds, at: network, text: "SSH, console login"}
    - {id: n-r1, lane: r1, at: network, text: bootcmd}
    - {id: n-r2, lane: r2, at: network, text: write_files}
    - {id: n-r3, lane: r3, at: network, text: users_groups}
    - {id: n-r4, lane: r4, at: network, text: ssh}
    - {id: c-unit, lane: unit, at: config, text: cloud-config}
    - {id: c-holds, lane: holds, at: config, text: nothing}
    - {id: c-r1, lane: r1, at: config, text: timezone}
    - {id: c-r2, lane: r2, at: config, text: runcmd (writes script)}
    - {id: f-unit, lane: unit, at: final, text: cloud-final}
    - {id: f-holds, lane: holds, at: final, text: nothing}
    - {id: f-r1, lane: r1, at: final, text: package install}
    - {id: f-r2, lane: r2, at: final, text: write_files_deferred}
    - {id: f-r3, lane: r3, at: final, text: ansible}
    - {id: f-r4, lane: r4, at: final, text: scripts_user}
simulate:
  - caption: "Detect: ds-identify checks which platform this is. Finding one, it enables cloud-init; finding none, it disables it."
    pins: {now: detect}
    mark: {d-r1: info}
  - caption: "Local runs as soon as / is writable, and it must hold back the network. It finds a local datasource and, on a first boot, writes the network configuration, so no stale settings from the image come up."
    pins: {now: local}
    mark: {l-holds: warn, l-r2: info}
  - caption: "Network runs once the network is up and holds back SSH and console logins. It reads the user-data and runs cloud_init_modules: bootcmd, write_files, then users_groups and ssh, which create the accounts and keys."
    pins: {now: network}
    mark: {n-holds: warn, n-r3: ok, n-r4: ok}
  - caption: "Config holds nothing back. Its modules have little effect on the rest of the boot. runcmd only writes your commands into a script here; it doesn't run them."
    pins: {now: config}
    mark: {c-r2: info}
  - caption: "Final runs last, like the old rc.local. Packages install, deferred files are written, tools such as Ansible can run, and scripts_user finally runs the runcmd script."
    pins: {now: final}
    mark: {f-r1: ok, f-r2: ok, f-r4: ok}
  - caption: "The boot is done, and cloud-init status --wait returns. On the next boot bootcmd runs again (it runs on every boot), but the once-per-instance modules don't."
    pins: {now: null}
    mark: {n-r1: {text: every boot, tone: info}, n-r3: muted, n-r4: muted, c-r2: muted, f-r1: muted, f-r4: muted}
```

Three consequences of this order catch people out:

- **`runcmd` runs late.** It is listed in the Config stage, but the module only writes a script. `scripts_user` runs that script in Final, after packages are installed. That is useful: your commands can use the software you asked for.
- **`write_files` runs early.** It runs in Network, before `users_groups` creates accounts and long before packages install. A file that belongs to a new user, or that goes into a package's folder, should set `defer: true`. The module then writes it in Final, "after users are created and packages are installed".
- **SSH waits for cloud-init.** Logins are held back until the Network stage has created users and keys, so a slow Network stage looks like a server that won't accept SSH yet.

<details class="deeper"><summary>Going deeper: changing a module's stage or frequency</summary>

The three lists `cloud_init_modules`, `cloud_config_modules` and `cloud_final_modules` live in `/etc/cloud/cloud.cfg`, with drop-in files in `/etc/cloud/cloud.cfg.d/*.cfg`. Each entry is a module name, or a list of the form `<name>, <frequency>[, <args>]`. The base configuration reference shows `[final_message, once]` turning a module that runs always into one that runs once. Image builders change these lists; on a normal host you leave them alone and write user-data instead.

</details>

```quiz
question: "Your user-data has runcmd: [systemctl enable --now nginx] and packages: [nginx]. Why does this work even though runcmd is a Config stage module and packages install in Final?"
choices:
  - text: "cloud-init sorts runcmd after packages by reading the file"
    why: "cloud-init doesn't reorder by content; the order comes from the module lists in cloud.cfg."
  - text: "runcmd only writes a script in Config; scripts_user runs it in Final, after package installation"
    correct: true
    why: "In the stock final list, package_update_upgrade_install comes first and scripts_user near the end, so nginx is installed before the command runs."
  - text: "It doesn't work: the command fails because nginx isn't installed yet"
    why: "It would fail if runcmd ran its commands in Config, but it only writes them there."
```

## Writing a #cloud-config file

**The plain idea.** A cloud-config file describes the state you want, not the steps to get there. You say "there is a user called ops with this key" and cloud-init's modules work out how to make it true on this distribution, whether it uses `apt` or `dnf`. The first line must be exactly `#cloud-config`; cloud-init's debugging guide lists a missing header as one of the two most common user-data mistakes. Without it, the file isn't read as cloud-config.

**Why a description and not a script?** This is the lesson's own reasoning, not cloud-init's. A script does what you wrote, in the order you wrote it, on the distribution you wrote it for. A cloud-config file leaves the "how" to cloud-init, so one file works on several distributions and can be checked for mistakes before it runs. You give up some freedom: a module can do only what its keys offer. For everything else there is runcmd, which is a script again, with a script's problems.

Here is a small file built from the keys in cloud-init's module reference. The key is a placeholder, shortened.

```text
#cloud-config
users:
  - name: ops
    groups: [adm]
    sudo: "ALL=(ALL) NOPASSWD:ALL"
    shell: /bin/bash
    ssh_authorized_keys:
      - ssh-ed25519 AAAA...(shortened) ops@laptop
ssh_pwauth: false
write_files:
  - path: /etc/motd
    content: |
      Managed by cloud-init. Changes by hand will be lost.
package_update: true
packages:
  - nginx
runcmd:
  - [systemctl, enable, --now, nginx]
```

Each key maps to one module, and each module runs in one stage. Step through the file to see what each key changes on the host.

```show
title: What each key of the file does to the host
text: Step through the file's keys in the order the modules run them, and see which module handles each one and what it leaves behind.
simplifies: "The file above; defaults are from cloud-init's module reference. Distribution differences (apt or dnf, group names) are left out."
scene:
  type: table
  from: "cloud-init docs, Module reference and config/cloud.cfg.tmpl"
tables:
  "#cloud-config keys":
    columns: [key, module, stage, on the host]
    rows: []
simulate:
  - caption: "write_files runs first, in the Network stage. /etc/motd gets the text, owned by root:root with mode 0644, the module's defaults. An existing file is overwritten."
    tables: {"#cloud-config keys": {set: [[write_files, write_files, Network, "/etc/motd, root:root 0644"]]}}
    mark: {"#cloud-config keys": {write_files: ok}}
  - caption: "users_groups creates ops with the adm group, a bash shell and a sudo rule. cloud-init doesn't check the sudo rule's syntax. lock_passwd defaults to true, so ops can't log in with a password."
    tables: {"#cloud-config keys": {set: [[users, users_groups, Network, "account ops, adm, sudo rule"]]}}
    mark: {"#cloud-config keys": {users: ok}}
  - caption: "The user's ssh_authorized_keys list goes into that user's authorized keys file, so ops can log in with the matching private key."
    tables: {"#cloud-config keys": {set: [[ssh_authorized_keys, users_groups, Network, "ops's .ssh/authorized_keys"]]}}
    mark: {"#cloud-config keys": {ssh_authorized_keys: ok}}
  - caption: "ssh_pwauth: false switches SSH password authentication off. The module notes that SSH may need a restart before the change applies."
    tables: {"#cloud-config keys": {set: [[ssh_pwauth, set_passwords, Network, SSH password logins off]]}}
    mark: {"#cloud-config keys": {ssh_pwauth: ok}}
  - caption: "In Final, package_update runs the package update first, then packages installs nginx with the distribution's package manager."
    tables: {"#cloud-config keys": {set: [[package_update, package_update_upgrade_install, Final, update before any install], [packages, package_update_upgrade_install, Final, nginx installed]]}}
    mark: {"#cloud-config keys": {package_update: ok, packages: ok}}
  - caption: "runcmd wrote its script back in Config. scripts_user runs it now, so nginx starts and is enabled for later boots. Every key has run, each once for this instance."
    tables: {"#cloud-config keys": {set: [[runcmd, runcmd + scripts_user, "Config, run in Final", nginx enabled and started]]}}
    mark: {"#cloud-config keys": {runcmd: ok}}
```

**Check the file before you boot it.** A YAML mistake or a misspelled key wastes a whole boot. `cloud-init schema` checks a file against cloud-init's published schema. You run it on any machine with cloud-init installed:

```text
cloud-init schema -c user-data --annotate
```

| Part | What it means |
|---|---|
| `schema` | validate cloud-config against the schema |
| `-c user-data` | the file to check (`--config-file` in long form) |
| `--annotate` | print the file back with each error tagged on its line |

The debugging guide shows what an annotated error looks like. Lines are tagged `# E1`, `# E2` and so on, and a summary follows, such as this one from that guide:

```text
# Errors: -------------
# E1: Additional properties are not allowed ('invalid_key' was unexpected)
```

Read it as: error 1 is a key the schema doesn't know, named in the quotes. On an instance that has already booted, `sudo cloud-init schema --system --annotate` checks the user-data it was really given.

<details class="deeper"><summary>Going deeper: other user-data formats</summary>

cloud-config is one of several formats, each recognized by its first line. A file starting with `#!` is a **user-data script**: one shell script that cloud-init runs once per instance in the Final stage, through `scripts_user`. AWS's guide notes such scripts run as root. Other formats wrap formats: a MIME (Multipurpose Internet Mail Extensions) multi-part file can carry a cloud-config part and a script part together, and further types `text/x-shellscript-per-boot` and `text/x-shellscript-per-once` change how often a script runs.

</details>

```quiz
question: "Your file creates the user deploy and writes /home/deploy/.config/app.ini with owner deploy:deploy. The file is missing after boot. What is the most likely cause, and the fix?"
choices:
  - text: "write_files ran in Network before users_groups created deploy; set defer: true"
    correct: true
    why: "write_files comes before users_groups in the stock list. With defer: true the file is written in Final, after users exist."
  - text: "write_files can't write into home folders; use runcmd instead"
    why: "write_files can write to any path and creates missing parent folders; the problem is timing, not the path."
  - text: "The owner must be root:root"
    why: "root:root is only the default owner; any existing user may own the file."
```

## Once per instance: the instance-id

**The plain idea.** Most of cloud-init's modules are marked once-per-instance. On every boot cloud-init keeps a cache of what it did. It compares the instance ID it cached with the one the datasource reports now. If they match, this is an old instance rebooting, and it runs only the per-boot work. If they differ, or there is no cache, this is a first boot, and it runs everything again.

Think of a hotel key card. It opens your room for your stay, however many times you come and go. A new guest gets a new card, even for the same room. Where the analogy stops: cloud-init doesn't refuse an old instance-id; it just assumes nothing new needs doing.

Three things follow:

- **Editing user-data on a running instance does nothing on reboot.** The instance ID hasn't changed. The NoCloud page says it outright: to apply new user-data, change the `instance-id` or start from a fresh disk.
- **A copied image notices that it is new.** A golden image captured from a running instance carries the old cache. The new instance has a new ID, so cloud-init cleans the cache and runs first-boot configuration again, including new SSH host keys.
  - That is the default mode, `manual_cache_clean: false`.
  - With `manual_cache_clean: true` (trust mode) cloud-init never detects a new instance from the cache, so you must clean it before capturing the image.
- **Leftovers stay on disk.** AWS's guide points out that user-data scripts are copied to `/var/lib/cloud/instances/<instance-id>/` and not deleted, so delete them before you make an image from the instance.

To prepare an image yourself, on the machine you are about to capture:

```text
sudo cloud-init clean --logs --machine-id --seed
```

| Part | What it means |
|---|---|
| `clean` | remove cloud-init's cache and artifacts, so the next boot is a first boot |
| `--logs` | also remove cloud-init's log files in `/var/log/` |
| `--machine-id` | set `/etc/machine-id` to `uninitialized`, so each copy gets its own systemd machine ID |
| `--seed` | remove the seed directory, `/var/lib/cloud/seed/` |

<details class="deeper"><summary>Going deeper: why cloud-init sometimes just trusts the cache</summary>

By default cloud-init asks the datasource for the instance ID at every boot and compares. Its documentation calls this the check mode, and lists two ways in which it can go wrong ([First boot determination](https://docs.cloud-init.io/en/latest/explanation/first_boot.html)):

- **The metadata service doesn't answer.** Without a current ID there is nothing to compare, and cloud-init can't tell a first boot from a later one.
- **Somebody else answers.** Think of a device in a public place. Whoever can plug in a disk with a seed on it, and a different instance ID, can make cloud-init treat this boot as a first boot and set the device up again with their configuration.

Trust mode avoids both by believing the cache and not asking. Its risk is the other way round. An image captured in that mode, without cleaning it first, starts copies that all think they are the original. They skip every first-boot job, including making new SSH host keys, which the documentation names as a security problem.

</details>

<details class="deeper"><summary>Going deeper: the first boot is a bad moment to make a key</summary>

A new key is only as good as the random numbers behind it. The kernel collects randomness from events it can't predict, and a machine that has just started has seen few of them. In 2012 Nadia Heninger and three colleagues collected keys from across the internet and found many that were shared, or weak enough to work out. Most came from devices without a screen or keyboard, such as routers and firewalls, that made their keys automatically at first boot. They reproduced the cause, which they called a boot-time entropy hole in Linux's random number generator ([Heninger and others](https://factorable.net/weakkeys12.extended.pdf)).

In this lesson's own reasoning, a virtual server at its first boot is in a similar position: no keyboard, no mouse, no history. A golden image can make it worse, if it also contains the saved random state of the original. The lesson for image builders is simple. Remove host keys, and don't copy anything else that is meant to be unpredictable or unique.

</details>

```quiz
question: "You fix a typo in a VM's NoCloud user-data, rebuild seed.iso with the same meta-data, and reboot. Nothing changes. Why?"
choices:
  - text: "The instance-id in meta-data is the same, so cloud-init sees a reboot, not a first boot"
    correct: true
    why: "cloud-init compares the cached instance ID with the current one; with no change it runs only per-boot work. Change the instance-id or use a fresh disk."
  - text: "NoCloud only reads the seed disk on the very first boot of the image"
    why: "The NoCloud page names the cause: with the same instance-id it isn't a first boot, so the once-per-instance modules don't run again."
  - text: "The typo stopped cloud-init from reading the file at all"
    why: "The fixed file is read; the once-per-instance rule is what keeps it from being applied."
```

## Installer answer files: kickstart, preseed and autoinstall

**The plain idea.** An installer asks questions: language, disks, packages, users. An **answer file** answers all of them in advance, so the install runs unattended. The pykickstart reference describes a kickstart file as "a single file containing the answers to all the questions that would normally be asked during a typical installation."

**Why three formats?** Each one grew out of its own installer. The kickstart reference explains the wish behind all of them: many administrators would rather use an automated method, and Red Hat created kickstart to answer that need ([Kickstart reference](https://pykickstart.readthedocs.io/en/latest/kickstart-docs.html)).

Debian could use something it already had. Its packages ask their questions through one shared system, **debconf**, which stores the answers in a database and can skip questions. Wichert Akkerman and Joey Hess describe it in its specification ([Debconf specification](https://www.debian.org/doc/packaging-manuals/debconf_specification.html)).

Preseeding sets values for those same debconf questions, so that they are normally not asked ([Debian installation guide, preseeding](https://www.debian.org/releases/stable/amd64/apbs02.en.html)). So a preseed file is a list of debconf answers and not a language of its own. It is powerful, because any question can be answered, but you need to know the internal name of each question.

Ubuntu's autoinstall came with a new installer and uses YAML instead of preseed's format ([Ubuntu, autoinstall](https://canonical-subiquity.readthedocs-hosted.com/en/latest/intro-to-autoinstall.html)). Cloud-config is YAML as well, which is why an autoinstall file can travel inside cloud-init user-data, as described below.

It is like filling in a form at a clinic before your appointment, so the nurse doesn't have to ask. Where the analogy stops: if you leave a question blank, the kickstart installer doesn't skip it. It stops and asks, and the install is no longer unattended until someone answers.

**Kickstart on RHEL and Fedora.** Anaconda, the RHEL and Fedora installer, reads kickstart. The file starts with commands, then has sections, each closed with `%end`. This sketch uses only commands from the pykickstart reference; the addresses, user and key are placeholders.

```text
url --url=http://repo.example/os/$releasever/$basearch
lang en_US.UTF-8
keyboard --vckeymap=us
timezone --utc Europe/Berlin
network --bootproto=dhcp --device=ens3
clearpart --all --initlabel
autopart
bootloader --location=mbr
rootpw --lock
user --name=ops --groups=wheel
sshkey --username=ops "ssh-ed25519 AAAA...(shortened) ops@laptop"
reboot

%packages
httpd
-autofs
%end

%post --log=/root/ks-post.log
systemctl enable httpd
%end
```

```show
title: How Anaconda works through a kickstart file
text: Step through the file in the order the installer uses it, not the order it is written.
simplifies: "Behavior from the pykickstart reference; logging, %pre-install, %onerror and the install itself are left out."
scene:
  type: tree
  layout: outline
  from: "pykickstart docs, Kickstart Syntax Reference"
  nodes:
    - {id: ks, label: ks.cfg}
    - {id: cmds, parent: ks, label: commands}
    - {id: src, parent: cmds, label: url}
    - {id: lang, parent: cmds, label: "lang, keyboard, timezone"}
    - {id: disk, parent: cmds, label: "clearpart, autopart"}
    - {id: boot, parent: cmds, label: bootloader}
    - {id: users, parent: cmds, label: "rootpw, user, sshkey"}
    - {id: reboot, parent: cmds, label: reboot}
    - {id: pre, parent: ks, label: "%pre … %end"}
    - {id: pkgs, parent: ks, label: "%packages … %end"}
    - {id: post, parent: ks, label: "%post … %end"}
simulate:
  - caption: "The installer parses the whole file first. Any required command that is missing (lang, keyboard, timezone, bootloader, partitioning) means it will stop and ask that question."
    mark: {ks: info, lang: ok, boot: ok}
  - caption: "A %pre script, if there is one, runs right after parsing, outside the installed system. The network works but names don't resolve yet, so it can use IP addresses only."
    mark: {pre: {text: not in chroot, tone: muted}}
  - caption: "clearpart --all --initlabel erases every partition and writes a new disk label; autopart then creates root, swap and boot partitions. This is where a wrong disk choice destroys data."
    mark: {disk: {text: erases disks, tone: warn}}
  - caption: "%packages installs the Core group (always selected), adds httpd and leaves out autofs, which the minus sign excludes."
    mark: {pkgs: ok}
  - caption: "rootpw --lock locks root; user creates ops, locked until it has a password; sshkey gives ops a key for SSH logins."
    mark: {users: ok}
  - caption: "%post runs once the install is complete, by default inside the new system (a chroot), and logs to the file --log names. Then reboot restarts the machine; without it, the installer halts and waits for a key."
    mark: {post: {text: in chroot, tone: ok}, reboot: ok}
```

**How the installer finds the file.** You add `inst.ks=` to the installer's kernel command line:

| Boot option | What the installer does |
|---|---|
| `inst.ks=http://<server>/<path>` | downloads the file over HTTP (Hypertext Transfer Protocol); HTTPS (HTTP Secure) and FTP work too |
| `inst.ks=nfs:<server>:/<path>` | reads it from a Network File System (NFS) share |
| `inst.ks` with no value | looks for `nfs:<next_server>:/<filename>`, both taken from the DHCP (Dynamic Host Configuration Protocol) answer |
| `inst.ks.sendmac` | adds HTTP headers with the media access control (MAC) addresses of all network cards, so a server can hand each machine its own file |

For any form, the path defaults to `/ks.cfg` if left out. A storage device labeled `OEMDRV` with the file at `/ks.cfg` is also discovered automatically at boot, and that kickstart file is used.

**After an install.** Anaconda writes a kickstart file of the choices that were made to `/root/anaconda-ks.cfg`. That is the easiest way to start: install one machine by hand, then copy that file and edit it. Before you use an edited file, `ksvalidator` from the pykickstart package checks it, on any machine with that package:

```text
ksvalidator -e ks.cfg
```

| Part | What it means |
|---|---|
| `ksvalidator` | check a kickstart file's syntax |
| `-e` | stop at the first warning or error (by default it reports them all) |
| `ks.cfg` | the file to check |

Its manual is honest about its limits. It can't check `%pre` or `%post` scripts or the `%packages` section, and it can't promise the file will install, because it doesn't know what is already on the disks.

**Preseed on Debian.** Debian's installer reads a **preseed** file of `debconf` answers, one per line: an owner, a question and a type, then the value. Debian's example file has `d-i netcfg/get_hostname string unassigned-hostname`. It is used like this:

- **Loading it.** The installer can load it from its initial RAM disk, from a file on the media (`preseed/file=`) or over the network with `auto url=http://webserver/path/preseed.cfg` at the boot prompt. `auto` delays the language and keyboard questions until the preseed file has had a chance to answer them.
- **Last commands.** `preseed/late_command` runs commands at the end, while the new system is still mounted at `/target`.
- **Writing and checking one.** On a machine installed by hand, `debconf-get-selections --installer` prints the installer's answers as a starting point, and `debconf-set-selections -c preseed.cfg` checks a file's syntax.

**Autoinstall on Ubuntu.** Ubuntu Server 20.04 and later, and Ubuntu Desktop 23.04 and later, use **autoinstall** instead: a YAML file starting with `version: 1`. The suggested way to deliver it is cloud-init itself: a `#cloud-config` user-data with an `autoinstall:` key. It can also be an `autoinstall.yaml` file on the install media. One behavior differs from preseed: an unanswered question doesn't stop the install. The installer takes the default, and fails if there is no default.

```quiz
question: "A kickstart install that should be unattended stops at the time zone screen on some machines only. Where do you look first?"
choices:
  - text: "The kickstart file those machines got, for a missing timezone command"
    correct: true
    why: "When a required command is missing the installer asks for it. If only some machines stop, they probably received a different file, for example from inst.ks.sendmac matching."
  - text: "The %post section"
    why: "%post runs after the install, so it can't make the installer stop at a question."
  - text: "The disks: timezone questions mean the partitioning failed"
    why: "The time zone is its own required command; partitioning problems show up at the storage step."
```

## Keeping secrets out of user-data

**The plain idea.** User-data feels private because you typed it into a launch form. It isn't. AWS's guide warns that instance metadata and user-data are "not protected by authentication or cryptographic methods": anyone with access to the instance, and possibly any software running on it, can read them. So user-data must never hold passwords or long-lived keys.

It is like taping the house key under the doormat. Whoever reaches the door finds it. Where the analogy stops: here the "door" can be any program on the instance, even a web application tricked into fetching a local web address for an attacker. That attack is called **server-side request forgery (SSRF)**, and it is why AWS added the IMDSv2 token, with its hop limit of 1.

<details class="deeper"><summary>Going deeper: how a PUT request and a hop count stop an attacker</summary>

The IMDSv2 rules look arbitrary until you see which mistakes they are aimed at. Colm MacCárthaigh explained them for AWS in 2019 ([AWS Security Blog](https://aws.amazon.com/blogs/security/defense-in-depth-open-firewalls-reverse-proxies-ssrf-vulnerabilities-ec2-instance-metadata-service/)):

- **Asking for the token needs a PUT.** An attacker who tricks a web application can usually make it fetch an address, which is a GET. Badly configured web application firewalls also rarely pass a PUT on. So most of these tricks fail at the first step.
- **The token must be sent in a header.** The attacker would have to control the method and the headers of the tricked request, not only its address.
- **Requests that came through a proxy are refused.** A proxy normally adds a header called X-Forwarded-For, and the service gives no token to a request that has one.
- **The answer can travel one hop.** Every router lowers a counter in the packet by one and throws the packet away at zero. The token's packet starts at one, so it can't leave an instance that is wrongly set up as a router.

None of these is a login. Any program on the instance can still ask for a token and get one. They stop people outside from borrowing a program inside, and they don't make user-data a safe place for a secret.

</details>

What cloud-init's documentation says:

- **Plain text passwords**: `plain_text_passwd` in `users` comes with the warning "An exposed plain text password is an immediate security concern". Even a password hash in `passwd` "is a security risk if the cloud-config can be intercepted".
- **Who reads the copy on the instance**: cloud-init stores what it read as instance data. Non-root users see only redacted values for user-data and the datasource's meta-data; the full data is in `/run/cloud-init/instance-data-sensitive.json`, which only root can read.

The safe pattern follows from those warnings:

- **Public keys, not passwords.** A public key in `ssh_authorized_keys` is safe to expose, because only its private half logs in. Keep `lock_passwd` at its default, true, and `ssh_pwauth: false`. `hardening-ssh-keys` covers the keys themselves.
- **Fetch secrets after boot** from a secrets store, with credentials the platform gives the instance, rather than putting them in user-data.
- **Kickstart and preseed have the same problem.** `rootpw` is plain text unless you add `--iscrypted`, and `inst.sshd`, which starts SSH during installation for debugging, comes with Anaconda's caution that root has no password by default. Serve answer files over HTTPS on a network you trust: Debian's wiki warns that preseed downloads over plain HTTP "are vulnerable to man-in-the-middle spoof attacks".

```quiz
question: "A colleague puts a database password in user-data, 'because only root can read it on the instance'. What is wrong with that reasoning?"
choices:
  - text: "Nothing: the sensitive instance data file is root-only"
    why: "That protects the copy on disk, not the source: the metadata service hands user-data to any program on the instance that asks."
  - text: "The metadata service has no authentication, so any program on the instance, or an SSRF bug in one, can fetch it"
    correct: true
    why: "AWS warns that user-data isn't protected by authentication or encryption. Fetch the secret from a secrets store after boot instead."
  - text: "user-data is deleted after the first boot, so the password would be lost"
    why: "It isn't deleted: AWS notes that user-data scripts stay under /var/lib/cloud/instances/."
```

## What goes wrong and how you'd see it

**The plain idea.** A first boot runs with nobody watching, so problems show up as a symptom later: you can't log in, a package is missing, or the boot never seems to finish. cloud-init leaves three things to read afterwards: its status, its logs and its record of the platform it found.

**Start with the status.** On the instance, if you can get in (through the serial console if SSH fails):

```text
cloud-init status --long
```

| Part | What it means |
|---|---|
| `status` | report whether cloud-init is still running or done |
| `--long` | add detail: the extended status, how cloud-init was enabled, the datasource and any errors |

cloud-init's command reference shows this output while it is still running:

```text
status: running
extended_status: running
boot_status_code: enabled-by-generator
detail: DataSourceLXD
errors: []
recoverable_errors: {}
```

Field by field: `status` becomes `done` when the boot's work is finished. `boot_status_code` says how cloud-init came to be enabled; here it reads `enabled-by-generator`. `detail` names the datasource it used, here LXD's. `errors` lists failures and `recoverable_errors` lists problems it worked around. The command's exit code tells a script the same: 0 for no errors, 1 for a crash, 2 for a finished run with recoverable errors.

**Then the logs.** `/var/log/cloud-init.log` is cloud-init's own detailed log, and `/var/log/cloud-init-output.log` captures the console output, including your commands' output. The debugging guide's advice is to find the errors and read the lines just before them. `/run/cloud-init/ds-identify.log` records the platform check.

| Symptom | What is probably wrong | Where you see it |
|---|---|---|
| No user, no key, nothing configured | no datasource found, so cloud-init didn't run | `ds-identify.log`; status of the four cloud-init services |
| User-data has no effect at all | first line isn't `#cloud-config`, or the YAML doesn't parse | `cloud-init schema --system --annotate` |
| Changes to user-data have no effect | same instance-id, so not a first boot | the instance-id in meta-data |
| A file is missing or owned by root | written before its user or package existed | `defer: true` missing; `cloud-init.log` |
| `cloud-init status --wait` never returns | a `bootcmd` or `runcmd` command that never ends | `systemctl --failed`, `systemctl list-jobs --after` |
| Can't log in with a password | `lock_passwd` defaults to true; `ssh_pwauth` | that's by design: use a key |
| Kickstart stops at a screen | a required command missing | the kickstart file; `ksvalidator` |
| `%post` can't resolve names | with DHCP, `/etc/resolv.conf` isn't complete yet during `%post` | the `%post` log named by `--log` |

Two warnings from cloud-init's documentation belong here. Don't write files under `/tmp` from `bootcmd`, `runcmd` or `write_files`, because it races with `systemd-tmpfiles-clean`; use a folder under `/run`. And a `runcmd` that calls `cloud-init status --wait` deadlocks: it waits for the very boot it belongs to.

```quiz
question: "A new VM accepts SSH as ops, but nginx isn't installed and cloud-init status --long lists an error. What does that tell you about where to look?"
choices:
  - text: "The Network stage worked (users and keys exist), so look at the Final stage's package step in the logs"
    correct: true
    why: "Users and keys come from the Network stage; packages install in Final. cloud-init-output.log shows the package manager's own error, such as an unreachable mirror."
  - text: "The datasource wasn't found"
    why: "Then ops wouldn't exist either: the user and key came from the same user-data."
  - text: "The YAML is invalid, so nothing ran"
    why: "Invalid user-data wouldn't have created ops with its key, which did happen."
```

## Summary

- Describe a host in files kept in version control, and rebuild it from them. A server changed by hand becomes a snowflake that nobody can rebuild.
- A golden image does the work before the copy is made. First-boot configuration does it on each new host. Many teams mix the two.
- cloud-init first finds its platform, then reads meta-data (facts about the instance) and user-data (what you asked for) from a datasource.
- cloud-init works in five stages. Users and keys are made in Network; packages install and your commands run in Final.
- Most modules run once per instance. The instance ID decides whether a boot counts as a first boot, so edited user-data does nothing on a plain reboot.
- Installers have their own answer files: kickstart on RHEL and Fedora, preseed on Debian, autoinstall on Ubuntu. They treat an unanswered question differently.
- User-data is not private. Put public keys in it, never passwords or long-lived secrets.
- When a first boot goes wrong, read cloud-init's status first, then its logs, and check the file against the schema.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Snowflake server | A server changed by hand until it is unique and nobody can rebuild it | Snowflakes, golden images and first-boot configuration |
| Golden image | A disk image prepared once with most of the configuration inside, then copied | Snowflakes, golden images and first-boot configuration |
| Configuration drift | The small unrecorded changes that turn a server into a snowflake | Snowflakes, golden images and first-boot configuration |
| Immutable server | A server that is replaced, never changed, after it starts | Snowflakes, golden images and first-boot configuration |
| Datasource | Where cloud-init reads its data, such as a metadata service or a seed disk | Where cloud-init's data comes from |
| NoCloud | The datasource that reads meta-data and user-data from a local disk or a server you name | Where cloud-init's data comes from |
| Boot stage | One of cloud-init's five steps: Detect, Local, Network, Config and Final | cloud-init's boot stages |
| cloud-config | The YAML user-data format that describes the state you want | Writing a #cloud-config file |
| Instance ID | The identifier cloud-init compares with its cache to recognize a first boot | Once per instance: the instance-id |
| Answer file | A file that answers an installer's questions in advance | Installer answer files: kickstart, preseed and autoinstall |
| SSRF | Server-side request forgery: tricking an application into fetching an address for an attacker | Keeping secrets out of user-data |

## Check your understanding

1. Your team rebuilds a web server from a golden image after a disk failure, and SSH clients warn that the host key changed. Is that a problem, and what would be worse?

   <details class="deeper"><summary>Answer</summary>

   It is expected: cloud-init deletes the image's host keys and generates new ones on a new instance (`ssh_deletekeys` defaults to true). Clients must learn the new key. Worse would be fifty servers sharing one host key from the image, because one leaked key would let an attacker pose as all of them.

   </details>

2. You must decide whether a setting belongs in the image, in user-data or in Ansible. How do you decide for: the nginx package, the server's host name, and a monthly change to nginx's configuration?

   <details class="deeper"><summary>Answer</summary>

   Software every host needs and that is slow to install can go in the image, or in `packages` if first-boot time doesn't matter. The host name is unique per instance, so it comes from meta-data or user-data, never the image. A change months later is configuration management's job: cloud-init applies most of its configuration once per instance, while Ansible brings the host back to the described state whenever it runs.

   </details>

3. A VM boots, but `cloud-init status --long` says `done` with `recoverable_errors` listed, and one file from `write_files` is missing. Which files do you read, in what order, and what are you looking for?

   <details class="deeper"><summary>Answer</summary>

   First the `recoverable_errors` entries, which name the module that complained. Then `/var/log/cloud-init.log`, searching for that module and reading the lines before the error. Look at when `write_files` ran compared with `users_groups`: a file for a user that didn't exist yet needs `defer: true`. Finally, run `cloud-init schema --system --annotate` to rule out a misspelled key.

   </details>

4. Kickstart and autoinstall behave differently when the answer file leaves a question unanswered. Which behavior would you rather have for 200 machines in a data center, and why?

   <details class="deeper"><summary>Answer</summary>

   Either can be right. Kickstart stops and asks, so a forgotten answer is noticed but blocks the install until someone is at the console. Autoinstall takes the default and fails only when there is none, so installs keep going but may quietly get a default you didn't choose. For 200 machines, validate the files first (`ksvalidator` for kickstart) so that neither behavior is ever needed.

   </details>

## Where you'll see this

- `containers-reading-vms`: cloud images, `virt-install --import` and `--cloud-init`, which builds the NoCloud seed disk this lesson describes.
- `systemd-reading-boot`: the boot that cloud-init's systemd services fit into.
- `containers-primer` and `containers-podman-run`: containers start from an image with options given at start, with no first boot for cloud-init to run in.
- `users-accounts-passwd-shadow`: the accounts and locked passwords that `users:` and `user --name` create.
- `hardening-ssh-keys`: key pairs and `authorized_keys`, the safe way in that `ssh_authorized_keys` and `sshkey` set up.
- `pkg-primer`: the package managers that `packages:` and `%packages` hand their lists to.
- `auto-iac-inventory` and `auto-iac-idempotence`: Ansible's inventory, and why running a playbook twice changes nothing the second time.
- `ans-play-linux-hosts`: Ansible doing the ongoing work on Linux servers: packages, users and a service.
- `auto-iac-tofu-basics`: OpenTofu creating infrastructure from code, the step before a host's first boot.

## Reference

- [Martin Fowler, "SnowflakeServer"](https://martinfowler.com/bliki/SnowflakeServer.html): hand-built unique servers, recipes in version control, rebuilding (Snowflakes, golden images and first-boot configuration)
- [cloud-init documentation, Boot stages](https://docs.cloud-init.io/en/latest/explanation/boot.html): Detect with ds-identify, Local, Network, Config and Final, their units, what each blocks, their module lists, `status --wait` (Where cloud-init's data comes from, cloud-init's boot stages)
- [cloud-init documentation, How cloud-init determines first boot](https://docs.cloud-init.io/en/latest/explanation/first_boot.html): the cache, comparing instance IDs, `manual_cache_clean`, check and trust, captured images and host key rotation (Once per instance)
- [cloud-init documentation, Datasources](https://docs.cloud-init.io/en/latest/reference/datasources.html): what a datasource is, over 30 supported, meta-data and user-data (Where cloud-init's data comes from)
- [cloud-init documentation, NoCloud](https://docs.cloud-init.io/en/latest/reference/datasources/nocloud.html): `CIDATA` label, `meta-data` with `instance-id`, `user-data`, optional files, `ds=nocloud;s=`, the GRUB semicolon, `genisoimage`, changing the instance-id to apply new user-data (Where cloud-init's data comes from, Once per instance)
- [cloud-init documentation, EC2 datasource](https://docs.cloud-init.io/en/latest/reference/datasources/ec2.html): the magic IP `169.254.169.254`, the `2009-04-04` paths, `metadata_urls`, `max_wait` 120 (Where cloud-init's data comes from)
- [cloud-init documentation, Module reference](https://docs.cloud-init.io/en/latest/reference/modules.html): bootcmd every boot; runcmd writing a script for scripts_user; write_files defaults, `defer`, overwriting; users and groups, `lock_passwd`, password warnings; ssh `ssh_deletekeys`; set_passwords `ssh_pwauth`; package_update_upgrade_install; the `/tmp` race (cloud-init's boot stages, Writing a #cloud-config file, Keeping secrets out, What goes wrong)
- [cloud-init source, config/cloud.cfg.tmpl](https://github.com/canonical/cloud-init/blob/main/config/cloud.cfg.tmpl): the stock module lists and their order, including ubuntu_autoinstall and ansible (cloud-init's boot stages)
- [cloud-init documentation, Base configuration](https://docs.cloud-init.io/en/latest/reference/base_config_reference.html): `/etc/cloud/cloud.cfg` and `cloud.cfg.d`, module entries with a frequency (cloud-init's boot stages)
- [cloud-init documentation, User-data formats](https://docs.cloud-init.io/en/latest/explanation/format.html), [Cloud config](https://docs.cloud-init.io/en/latest/explanation/format/cloud-config.html) and [User-data script](https://docs.cloud-init.io/en/latest/explanation/format/user-data-script.html): formats identified by their header, scripts run once per instance in Final (Writing a #cloud-config file)
- [cloud-init documentation, Cloud config examples](https://docs.cloud-init.io/en/latest/reference/examples.html): users with groups, sudo and shell; the Ansible example; write_files and runcmd (Writing a #cloud-config file, Snowflakes)
- [cloud-init documentation, command-line interface (CLI) commands](https://docs.cloud-init.io/en/latest/reference/cli.html): `status` options, its example output and exit codes; `schema` options; `clean` options (Writing a #cloud-config file, Once per instance, What goes wrong)
- [cloud-init documentation, Debug user-data](https://docs.cloud-init.io/en/latest/howto/debug_user_data.html): `schema --annotate` output, the missing `#cloud-config` header (Writing a #cloud-config file, What goes wrong)
- [cloud-init documentation, How to debug cloud-init](https://docs.cloud-init.io/en/latest/howto/debugging.html): the log files, `ds-identify.log`, the symptoms, the `status --wait` deadlock (What goes wrong)
- [cloud-init documentation, Instance data](https://docs.cloud-init.io/en/latest/explanation/instancedata.html): redacted values for non-root users, `instance-data-sensitive.json` root-only (Keeping secrets out)
- [AWS, Use instance metadata to manage your EC2 instance](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/ec2-instance-metadata.html): metadata and user-data not protected by authentication, no passwords in user-data (Keeping secrets out)
- [AWS, Use the Instance Metadata Service](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/configuring-instance-metadata-service.html): IMDSv2 session tokens, the PUT and its headers, 21,600 seconds, 401 without a token, hop limit 1, the example requests and answers (Where cloud-init's data comes from, Keeping secrets out)
- [AWS, Run commands when you launch an EC2 instance with user data input](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/user-data.html): user-data run once at first launch, scripts as root, `cloud-init-output.log`, scripts left under `/var/lib/cloud/instances/` (Once per instance, Writing a #cloud-config file)
- [pykickstart, Kickstart Syntax Reference](https://pykickstart.readthedocs.io/en/latest/kickstart-docs.html): what kickstart is, `/root/anaconda-ks.cfg`, section order and `%end`, required commands and prompting, `url`, `lang`, `keyboard`, `timezone`, `network`, `clearpart`, `autopart`, `bootloader`, `rootpw`, `user`, `sshkey`, `reboot`, `%packages`, `%pre`, `%post` and the chroot, resolv.conf in `%post` (Installer answer files, What goes wrong)
- [pykickstart, ksvalidator(1)](https://github.com/pykickstart/pykickstart/blob/master/docs/ksvalidator.1): what it checks, `-e`, its limits (Installer answer files)
- [Anaconda documentation, Boot options](https://anaconda-installer.readthedocs.io/en/latest/user-guide/boot-options.html): `inst.ks` forms, `/ks.cfg` default, no value and DHCP, `inst.ks.sendmac`, `inst.sshd` and its caution (Installer answer files, Keeping secrets out)
- [Anaconda documentation, Kickstart](https://anaconda-installer.readthedocs.io/en/latest/user-guide/kickstart.html): automatic discovery of a kickstart device (Installer answer files)
- [Debian Wiki, DebianInstaller/Preseed](https://wiki.debian.org/DebianInstaller/Preseed): what preseeding is, `auto url=`, `debconf-get-selections --installer`, `debconf-set-selections -c`, the HTTP spoofing warning (Installer answer files, Keeping secrets out)
- [Debian installation guide, Appendix B.2, Using preseeding](https://www.debian.org/releases/stable/amd64/apbs02.en.html): initrd, `preseed/file`, `preseed/url`, `auto` delaying the locale questions (Installer answer files)
- [Debian, example-preseed.txt](https://www.debian.org/releases/stable/example-preseed.txt): `d-i netcfg/get_hostname`, `preseed/late_command` and `/target` (Installer answer files)
- [Ubuntu installation documentation, Introduction to autoinstall](https://canonical-subiquity.readthedocs-hosted.com/en/latest/intro-to-autoinstall.html) and [Providing autoinstall configuration](https://canonical-subiquity.readthedocs-hosted.com/en/latest/tutorial/providing-autoinstall.html): YAML instead of preseed, defaults for unanswered questions, supported releases, delivery through cloud-init or `autoinstall.yaml`, `version: 1` (Installer answer files)
- [Ansible documentation, Introduction](https://docs.ansible.com/ansible/latest/getting_started/introduction.html): agentless, SSH with existing credentials, desired state, no changes when it already matches (Snowflakes, golden images and first-boot configuration)
- [Packer documentation, Introduction](https://developer.hashicorp.com/packer/docs/intro): identical machine images from a single source configuration (Snowflakes, golden images and first-boot configuration)
- Steve Traugott and Joel Huddleston, ["Bootstrapping an Infrastructure"](http://www.infrastructures.org/papers/bootstrap/bootstrap.html), USENIX Large Installation System Administration conference (LISA), 1998: 300 to 1,000 machines treated as one, version control and the gold server (Introduction)
- Steve Traugott and Lance Brown, ["Why Order Matters: Turing Equivalence in Automated Systems Administration"](http://www.infrastructures.org/papers/turing/turing.html), USENIX LISA, 2002: divergent, convergent and congruent hosts, and the order of changes (Snowflakes, golden images and first-boot configuration)
- Martin Fowler, ["PhoenixServer"](https://martinfowler.com/bliki/PhoenixServer.html), 10 July 2012: rebuilding against configuration drift, where the name comes from (Snowflakes, golden images and first-boot configuration)
- Kief Morris, ["ImmutableServer"](https://martinfowler.com/bliki/ImmutableServer.html), 13 June 2013: replacing servers instead of changing them (Snowflakes, golden images and first-boot configuration)
- [RFC 3927, Dynamic Configuration of IPv4 Link-Local Addresses](https://www.rfc-editor.org/rfc/rfc3927.html): what the 169.254.0.0/16 range is for (Where cloud-init's data comes from)
- Nadia Heninger, Zakir Durumeric, Eric Wustrow and J. Alex Halderman, ["Mining Your Ps and Qs: Detection of Widespread Weak Keys in Network Devices"](https://factorable.net/weakkeys12.extended.pdf), USENIX Security Symposium, 2012: weak keys made at first boot (Once per instance)
- Debian Project, [Debian GNU/Linux Installation Guide, Appendix B, Automating the installation using preseeding](https://www.debian.org/releases/stable/amd64/apbs02.en.html): preseeded questions are not asked, owner prefix for the debconf database (Installer answer files)
- Wichert Akkerman and Joey Hess, [Debconf specification](https://www.debian.org/doc/packaging-manuals/debconf_specification.html), The Debian Project: one shared system for package questions, and skipping them (Installer answer files)
- Colm MacCárthaigh, ["Add defense in depth against open firewalls, reverse proxies, and SSRF vulnerabilities with enhancements to the EC2 Instance Metadata Service"](https://aws.amazon.com/blogs/security/defense-in-depth-open-firewalls-reverse-proxies-ssrf-vulnerabilities-ec2-instance-metadata-service/), AWS Security Blog, 19 November 2019: why PUT, a header token, no proxies and one hop (Keeping secrets out)
