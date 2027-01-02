# Beyond the distribution: holds, alternatives and language packages

## Introduction

**The problem.** Most of a Linux server comes from its distribution: one set of packagers, one repository, one tool (`apt` or `dnf`) that knows every file it put on the disk. That works until the day you need an exception. The team wants one package kept at the version it tested. A vendor ships a newer build in a second repository. Two programs both want to answer to the name `editor`. A developer needs a Python library the distribution doesn't package.

**What this lesson covers.** Each exception has a proper tool, and each tool has a cost. This lesson walks through them in the order an administrator usually meets them: holding and pinning versions, choosing between programs with the alternatives system, dnf's module streams, and finally the language package managers `pip`, `npm` and `cargo`, which install software beside the distribution rather than through it.

```mermaid
flowchart TD
  R["distribution repository"] --> A["apt or dnf"]
  A --> S["/usr: the system's own files"]
  L["language registry<br/>PyPI, npm, crates.io"] --> P["pip, npm, cargo"]
  P --> V["a project folder<br/>or your home directory"]
  F["Flathub remote"] --> FP["flatpak"]
  FP --> D["desktop apps in a sandbox"]
```

The rule that keeps all three paths from fighting is simple to say: **each tool writes only to its own places.** Most of what goes wrong in this lesson is a tool writing somewhere that belongs to another.

**Where the tools came from.** Each history here explains one mechanism, so it sits in a "Going deeper" fold in the section that teaches it: who proposed retiring modularity in Fedora; where Python's virtual environments, Python Enhancement Proposal (PEP) 668 and crates.io came from; and when lock files arrived.

**Where this lesson fits.** This is the last reading of the *Installing software* module, after `pkg-reading-flatpak`; `pkg-troubleshooting` follows.

## Before you start

Read `pkg-primer` first. It explains packages, repositories, dependencies and the solver that `apt` and `dnf` use. This lesson also builds on two labs: `pkg-debian-apt`, where you put `jq` on hold, and `pkg-rpm-dnf`, where you installed and undid packages with `dnf`. If you have not met Python's virtual environments yet, `py-primer` introduces them.

This is a reading, not a lab. Its ideas span two distribution families and three language registries. Those registries are the Python Package Index (PyPI), the npm registry and crates.io, and PYITE's labs run with no internet connection, so there is nothing to install from. The commands below are shown and explained; you can try them on your own Debian or Red Hat Enterprise Linux (RHEL) machine.

## Concepts for this lesson

- **Hold**: a mark that tells apt not to install, upgrade or remove a package automatically. The `pkg-debian-apt` lab sets one.
- **Pin priority**: a number apt gives each available version of a package. The highest number becomes the version apt would install.
- **Candidate version**: the version `apt install` or `apt upgrade` would pick right now.
- **versionlock**: a dnf plugin (an add-on) that keeps a package at one version by hiding all the others.
- **Alternatives system**: a set of symbolic links (symlinks) that decides which of several installed programs runs when you type one generic name, such as `editor`.
- **Module stream**: in dnf, a named set of packages for one version line of a piece of software, such as `postgresql:9.6`.
- **Language package manager**: a tool such as `pip`, `npm` or `cargo` that installs libraries and tools from its language's own **registry**, the server that holds that language's packages.
- **Virtual environment (venv)**: a folder with its own Python package directory, separate from the system's.
- **Lock file**: a file that records the exact version, and often a hash, of every dependency a project uses.

## Holding a version: apt-mark hold, versionlock and excludes

**The plain idea.** You tested your scripts against one version of a tool, and you want the next routine upgrade to leave it alone. Think of a "do not disturb" sign on a hotel door: the housekeeping round skips the room, but the guest can still open the door and change anything. A hold works the same way. It stops changes made as a side effect of something else, not changes you ask for on purpose.

On Debian, apt-mark(8) says a hold "is used to mark a package as held back", which will "prevent the package from being automatically installed, upgraded or removed". You met this in `pkg-debian-apt`, where `apt remove -y jq` stopped with an error instead of removing the held `jq`. The workbook's run printed:

```text
Error: Held packages were changed and -y was used without --allow-change-held-packages.
```

The commands, run as root on your own Debian machine:

```text
apt-mark hold jq
apt-mark showhold
apt-mark unhold jq
```

| Part | Meaning |
|---|---|
| `apt-mark` | the tool that changes a package's marks in apt's and dpkg's records |
| `hold jq` | sets the hold on the package `jq` |
| `showhold` | lists every package on hold, one name a line |
| `unhold jq` | cancels the hold, so all actions are allowed again |

On RHEL and Fedora, the same job takes a **plugin**, an add-on that extends dnf. The versionlock plugin from the dnf-plugins-core collection "excludes all other versions" of a locked package, so dnf cannot move to a newer build. Its commands, as the dnf-plugins-core 4.4 documentation gives them:

```text
dnf versionlock add jq
dnf versionlock list
dnf versionlock delete jq
```

| Part | Meaning |
|---|---|
| `versionlock add jq` | locks `jq` to one build, preferring the installed one |
| `versionlock list` | shows every lock entry (plain `dnf versionlock` does the same) |
| `versionlock delete jq` | removes the matching entry; `clear` removes all of them |

The lock entries live in a file named by the `locklist` setting in `/etc/dnf/plugins/versionlock.conf`.

The plugin's documentation names two reasons to use it. One is the obvious one: protecting a package from
being updated. The other is subtler. It can also exclude a single bad version, "when it's necessary to
skip a specific release of a package that has known issues"
([versionlock documentation](https://dnf-plugins-core.readthedocs.io/en/latest/versionlock.html)). In the lesson's view, the second form is often the lighter touch: a full lock keeps you on the old version until someone remembers it, while skipping one bad release lets the next good one through.

dnf also has a blunter tool. The **`excludepkgs`** option in `/etc/dnf/dnf.conf` (or in one repository's section) hides packages from all operations, by name or by a glob, a wildcard pattern such as `kernel*`. A value in `[main]` applies to every repository. A lock keeps one version; an exclude hides a name completely.

<details class="deeper"><summary>Going deeper: a lock only works where dnf runs a transaction</summary>

The versionlock documentation warns that it "does not apply any excludes in non-transactional operations like repoquery, list, info". So `dnf list` can still show a newer version that `dnf upgrade` will never install. This is intended, and it is a common source of confusion: the newer build is there, just not for you. The command-line switch `--disableexcludes` turns off `excludepkgs` for one command (`all`, `main` or one repository's id), which is a quick way to test whether an exclude is what is hiding a package.

</details>

```quiz
question: "A server is on hold for a database package. A colleague runs a routine full upgrade. What happens to the database package?"
choices:
  - text: "It stays at its version; the rest of the system is upgraded"
    correct: true
    why: "A hold stops automatic upgrades, which is exactly what a routine upgrade would do to it."
  - text: "It is upgraded, because a full upgrade overrides holds"
    why: "Holds exist to survive routine upgrades; only an explicit, deliberate request changes a held package."
  - text: "The whole upgrade is refused until the hold is removed"
    why: "apt plans the upgrade without the held package; it refuses only when the plan would change the held package itself, as the remove in pkg-debian-apt did."
```

## Pinning: which repository wins in apt

**The plain idea.** A hold freezes one package. Pinning answers a different question: when two repositories both offer a package, which version should apt pick? Imagine two shops that sell the same item. You give each shop a score, and you buy from the shop with the higher score, even if the other one has a newer model. Unlike shopping, though, the score can also forbid a shop outright, or even let it sell you an older model.

apt gives every available version a **priority**. Then apt_preferences(5) states the rule in three lines: never downgrade unless an available version's priority is over 1000; install the highest-priority version; if priorities tie, install the newest. That winner is the **candidate version**.

The manual notes that "downgrading a package can be risky", and that none of apt's default priorities exceeds 1000: such high priorities can only be set in the preferences file.

The manual is just as frank about the whole feature. Preferences are "a strong power in the
hands of a system administrator", but can become "their biggest nightmare if used without care", because
apt doesn't question them
([apt_preferences(5)](https://manpages.debian.org/trixie/apt/apt_preferences.5.en.html)). It adds why
mixing releases is hard: packages from one release aren't tested together with those of another.

Where do the numbers come from? With no target release set, apt_preferences(5) says installed versions get 100 and versions not installed get 500. Archives marked `NotAutomatic`, such as Debian's experimental, get 1. Archives marked both `NotAutomatic` and `ButAutomaticUpgrades`, such as backports, get 100. That is why adding a backports repository doesn't upgrade your whole system: its versions start below the main archive's 500.

You change the numbers with a **preferences file**: `/etc/apt/preferences`, or a file in `/etc/apt/preferences.d/` with no extension or the `.pref` extension. Each record names packages, says which versions it matches, and gives a priority. This record is the manual's own example:

```text
Package: *
Pin: release a=unstable
Pin-Priority: 50
```

| Line | Meaning |
|---|---|
| `Package: *` | every package; this can also be one name, a glob, or a regular expression between slashes |
| `Pin: release a=unstable` | matches versions from the archive (suite) named `unstable`; `n=` would match a codename, `o=` an origin, `l=` a label |
| `Pin-Priority: 50` | the priority those versions get |

The priority's range decides what it allows. apt_preferences(5) lists them:

| Priority P | What apt will do |
|---|---|
| P ≥ 1000 | install the version even if it is a downgrade |
| 990 ≤ P < 1000 | install it even if it is not from the target release, unless the installed version is newer |
| 500 ≤ P < 990 | install it unless a target-release version exists or the installed version is newer |
| 100 ≤ P < 500 | install it unless another distribution has a version or the installed version is newer |
| 0 < P < 100 | install it only if no version of the package is installed |
| P < 0 | never install it |

The manual warns that P = 0 has undefined behavior, so never use it.

```show
title: "Two repositories, one package, a changing pin"
text: "Step through apt choosing a candidate version as the pin priority on the unstable repository changes."
simplifies: "One package with one version in each repository and no target release set. 'Older' and 'newer' stand for real version numbers; the priorities are apt_preferences(5)'s."
scene:
  type: table
  from: "apt_preferences(5), Debian trixie: default priorities, ranges and the a=unstable record"
tables:
  "one package, two sources":
    columns: [source, version, priority, apt does]
    rows:
      - [stable, older, "500", "…"]
      - [unstable, newer, "500", "…"]
  "preferences.d":
    columns: [record, matches]
    rows:
      - ["none yet", "…"]
simulate:
  - caption: "No preferences file. Neither version is installed, so both get 500. The priorities tie, and a tie goes to the newer version: unstable's becomes the candidate."
    tables: {"one package, two sources": {set: [[stable, older, "500", "not chosen"], [unstable, newer, "500", candidate]]}}
    mark: {"one package, two sources": {unstable: warn}}
  - caption: "You add the manual's record: every package from a=unstable gets 50. Now stable's 500 beats 50, and stable's older version is the candidate."
    tables:
      "one package, two sources": {set: [[stable, older, "500", candidate], [unstable, newer, "50", "not chosen"]]}
      "preferences.d": {set: [["Package: * (a=unstable)", "Pin-Priority: 50"]], del: ["none yet"]}
    mark: {"one package, two sources": {stable: ok, unstable: muted}}
  - caption: "apt installs stable's version. 50 is in the range 1 to 99: unstable's version would only be used if no version were installed, so upgrades never pull it in."
    tables: {"one package, two sources": {set: [[stable, older, "500", installed], [unstable, newer, "50", "only if none installed"]]}}
    mark: {"one package, two sources": {stable: ok}}
  - caption: "You need unstable's newer build of this one package, so a second record gives just this package 990 from unstable. 990 beats 500, and the newer version is not older than the installed one: it becomes the candidate."
    tables:
      "one package, two sources": {set: [[unstable, newer, "990", candidate], [stable, older, "500", "installed, not chosen"]]}
      "preferences.d": {set: [["Package: <this one> (a=unstable)", "Pin-Priority: 990"]]}
    mark: {"one package, two sources": {unstable: ok, stable: muted}}
  - caption: "The team decides unstable is off limits for this package after all, and changes that record to -1. A negative priority forbids the version outright."
    tables:
      "one package, two sources": {set: [[unstable, newer, "-1", never installed], [stable, older, "500", "installed, candidate"]]}
      "preferences.d": {set: [["Package: <this one> (a=unstable)", "Pin-Priority: -1"]]}
    mark: {"one package, two sources": {unstable: bad, stable: ok}}
  - caption: "In the end the installed stable version stays the candidate. The priorities, not the version numbers, decided each time; apt-cache policy with the package's name shows those priorities."
    mark: {"one package, two sources": {unstable: muted}}
```

To see what apt decided, apt-cache(8) says `apt-cache policy` with no arguments "will print out the priorities of each source", and with a package name it prints "detailed information about the priority selection of the named package". You'd run `apt-cache policy jq` on your own Debian machine and compare the priorities it shows with the ranges above.

<details class="deeper"><summary>Going deeper: pinning to a version, and the downgrade rule</summary>

A record can match versions instead of a release. The manual's example gives every `perl` version starting with 5.32 the priority 1001:

```text
Package: perl
Pin: version 5.32*
Pin-Priority: 1001
```

Because 1001 is at least 1000, apt will install a matching version even if that means a downgrade. That is powerful and easy to misuse: a priority over 1000 on a whole release (`Package: *`) can downgrade every package that release offers. Records can begin with `Explanation:` lines, which apt ignores; use them to say why the pin exists and who asked for it.

</details>

```quiz
question: "A host has Debian's stable archive and a backports repository with a newer build of one tool. Nothing is pinned. Which version does apt install, and why?"
choices:
  - text: "The stable version, because backports starts at priority 100 and stable at 500"
    correct: true
    why: "Backports is marked NotAutomatic and ButAutomaticUpgrades, which apt_preferences(5) gives 100, so stable's 500 wins until you pin backports higher."
  - text: "The backports version, because apt always picks the newest"
    why: "Newest wins only when priorities tie; here they don't."
  - text: "Neither, because two repositories offering one package is a conflict"
    why: "Several sources for one package are normal; priorities exist exactly to choose between them."
```

## One command, several programs: the alternatives system

**The plain idea.** Several installed programs can do the same job: `vim`, `nano` and `ed` are all text editors. Scripts and other programs want one stable name to call, such as `editor`, without caring which one is installed. The **alternatives system** gives each such job a generic name and lets the administrator, or a priority, decide which real program it points at.

It is like a company's "sales" phone number that forwards to whichever salesperson is on duty: callers never need the person's own number. The analogy stops at one point: the forwarding is a file on disk, a symlink, so a deleted program leaves the number ringing nowhere.

This is not the same as the "alternatives" in a `Depends:` line, which `pkg-primer` covers (`a | b`). Those choose which package to install; these choose which installed program runs.

On Debian, update-alternatives(1) explains the chain. The **generic name**, such as `/usr/bin/editor`, is a symlink to a name in the **alternatives directory**, `/etc/alternatives`. That one is a symlink to the real program. The middle step keeps every administrator's change inside `/etc`. The tool records its state in the **administrative directory**, `/var/lib/dpkg/alternatives`.

Two links instead of one look like a detour, until you ask who owns what. Files under /usr belong to
packages, and an administrator's decisions belong under /etc. With the extra link in the middle, changing
the default editor changes something only in /etc, and the manual gives that as the reason (it adds that the Filesystem Hierarchy Standard has reasons too)
([update-alternatives(1)](https://manpages.debian.org/trixie/dpkg/update-alternatives.1.en.html)).

In the lesson's own reasoning, the system then needs every package that provides the same name to take part, since it can't redirect a file from a package that doesn't.

The links that change together form a **link group**. Its **master link** decides the choice, and its **slave links**, such as the `editor.1.gz` manual page, follow it, so `man editor` always describes the program `editor` runs. Each alternative has a **priority**. In **automatic mode**, the group points at the highest-priority alternative. In **manual mode**, it keeps the administrator's choice.

The lesson's own reasoning: think of what happens without a manual mode. You choose one editor; next month a package with a higher
priority is installed, and your choice is gone. The mode works as a memory of *who* decided. As long
as no person has chosen, priorities may move the link. Once someone has, packages may come and go, and the
link stays unless something is broken.

Packages register themselves: the manual says update-alternatives is usually called from a package's `postinst` script to add an alternative and from `prerm` and `postrm` to remove it. The manual's own example of `--query editor` shows a group with two alternatives, `/bin/ed` at priority -100 and `/usr/bin/vim.basic` at priority 50, in automatic mode:

```text
Status: auto
Best: /usr/bin/vim.basic
Value: /usr/bin/vim.basic
Alternative: /bin/ed
Priority: -100
Alternative: /usr/bin/vim.basic
Priority: 50
```

Read it line by line: `Status` is the mode; `Best` is the highest-priority alternative; `Value` is where the link points now; then each `Alternative` with its `Priority`. Here Best and Value agree, as they always do in automatic mode. The manual's full example also lists the slave links of the group and of each alternative.

```show
title: "Where editor really points"
text: "Step through the editor link group from update-alternatives(1)'s example, then an administrator's choice and a removal."
simplifies: "The group has five slave links, one man page per language; one stands for all of them. The removal step is the behavior the manual describes for --remove."
scene:
  type: tree
  layout: outline
  from: "update-alternatives(1), dpkg 1.22.22 (Debian trixie): the --query editor example"
  nodes:
    - {id: grp, label: "link group: editor"}
    - {id: master, parent: grp, label: "/usr/bin/editor"}
    - {id: altl, parent: master, label: "/etc/alternatives/editor"}
    - {id: slave, parent: grp, label: "editor.1.gz (slave)"}
    - {id: cands, parent: grp, label: "alternatives"}
    - {id: vim, parent: cands, label: "/usr/bin/vim.basic · 50"}
    - {id: ed, parent: cands, label: "/bin/ed · -100"}
simulate:
  - caption: "A script runs editor. /usr/bin/editor is not a program: it is a symlink to /etc/alternatives/editor, which is a symlink too."
    mark: {master: {text: symlink, tone: info}, altl: {text: symlink, tone: info}}
  - caption: "The group is in automatic mode, so it points at the highest priority. vim.basic's 50 beats ed's -100: /etc/alternatives/editor points at /usr/bin/vim.basic."
    mark: {grp: {text: auto, tone: info}, vim: {text: "best, chosen", tone: ok}, ed: {text: available, tone: muted}, altl: {text: "→ vim.basic", tone: ok}}
  - caption: "The slave link follows the master: the editor man page points at vim's manual, so man editor matches the program that runs."
    mark: {slave: {text: "→ vim.1.gz", tone: ok}}
  - caption: "The administrator runs update-alternatives --config editor and picks /bin/ed. The group switches to manual mode and keeps that choice, even though vim.basic has the higher priority."
    mark: {grp: {text: manual, tone: warn}, ed: {text: chosen, tone: ok}, vim: {text: "best, not chosen", tone: muted}, altl: {text: "→ /bin/ed", tone: warn}, slave: {text: "→ ed.1.gz", tone: warn}}
  - caption: "The package that provides /bin/ed is removed. Its maintainer script removes the alternative; the link pointed at it, so the tool moves the link to another alternative and puts the group back in automatic mode."
    mark: {ed: {text: removed, tone: bad}, grp: {text: auto, tone: ok}, vim: {text: "best, chosen", tone: ok}, altl: {text: "→ vim.basic", tone: ok}, slave: {text: "→ vim.1.gz", tone: ok}}
  - caption: "In the end editor runs vim.basic again, in automatic mode. update-alternatives --display editor shows the mode, the current target and every alternative with its priority."
    mark: {ed: {text: removed, tone: muted}}
```

The commands, run as root on your own Debian machine:

```text
update-alternatives --display editor
update-alternatives --config editor
update-alternatives --auto editor
```

| Part | Meaning |
|---|---|
| `--display editor` | shows the group's mode, its master and slave links, where it points now, every alternative and the best one |
| `--config editor` | lists the alternatives and asks you to pick one; picking anything but the automatic entry can leave the group in manual mode |
| `--auto editor` | returns the group to automatic mode and points it at the highest priority |
| `editor` | the group's name, which is also its name in `/etc/alternatives` |

`--set editor /bin/ed` makes the same choice as `--config` without a question, for scripts. To add an alternative yourself, `--install` takes four arguments in this order: the generic link, the group's name, the real program's path, and the priority.

**On RHEL**, the same system is the `alternatives` command. Its manual calls it "a reimplementation of the Debian alternatives system", "rewritten primarily to remove the dependence on perl". The commands match (`--install`, `--config`, `--display`, `--auto`, `--set`, `--remove`, `--list`); its state lives in `/var/lib/alternatives`, and its manual calls the two kinds of link the **leader** and the **follower** links.

The lab image has two editors installed, so the same chain can be read on a real host:

```show
title: The editor alternative on a Debian 13 lab host
text: Step through the editor link group in a throwaway PYITE lab container, from the name programs call to the file that runs.
simplifies: "Only the main link is shown; the manual-page slave links (editor.1.gz in several languages) are cut."
scene:
  type: terminal
  host: "root@container: /"
  prompt: "#"
  from: "throwaway docker run --rm pyite/linux:latest (Debian 13), update-alternatives"
simulate:
  - caption: "Two programs in the image offer themselves as editor: nano and vim.basic."
    run:
      cmd: update-alternatives --list editor
      out: |
        /bin/nano
        /usr/bin/vim.basic
      hl: {"/bin/nano": info, "/usr/bin/vim.basic": info}
  - caption: "The chain is two symbolic links: /usr/bin/editor points into /etc/alternatives, and that link points at the chosen program."
    run:
      cmd: ls -l /usr/bin/editor /etc/alternatives/editor
      out: |
        lrwxrwxrwx 1 root root  9 May  3  2026 /etc/alternatives/editor -> /bin/nano
        lrwxrwxrwx 1 root root 24 May  3  2026 /usr/bin/editor -> /etc/alternatives/editor
      hl: {"-> /bin/nano": ok}
  - caption: "The group is in auto mode: it follows the highest priority, and nano is the best version. Choosing one with --config would switch it to manual mode."
    run:
      cmd: update-alternatives --display editor | head -3
      out: |
        editor - auto mode
          link best version is /bin/nano
          link currently points to /bin/nano
      hl: {"auto mode": info, "link currently points to /bin/nano": ok}
```

```quiz
question: "An editor group is in manual mode, pointing at a program the administrator chose. A newer editor package is installed with a higher priority. Where does editor point afterwards?"
choices:
  - text: "Still at the administrator's choice"
    correct: true
    why: "Manual mode keeps the administrator's choice; a higher priority only matters in automatic mode."
  - text: "At the new editor, because the highest priority always wins"
    why: "That is automatic mode. Choosing with --config put the group in manual mode, which keeps the choice until --auto."
  - text: "Nowhere, until the administrator chooses again"
    why: "Installing a new alternative adds it to the group; it doesn't break the existing link."
```

## Module streams in dnf, in outline

**The plain idea.** A distribution release lasts years, but software such as a database comes in several version lines. **Modularity** lets a repository offer several version lines of the same software side by side, and lets you choose one. A **stream** is, in dnf's words, "a collection of packages, a virtual repository", named by the module and the stream joined with a colon, such as `postgresql:9.6`. Only one stream of a module can be active at a time.

A stream is active if it is marked as the default or you enable it. dnf's command reference lists the main commands: `dnf module list` shows streams, their profiles and states; `dnf module enable` makes a stream's packages available; `dnf module install` installs a stream's **profiles**, named sets of its packages; `dnf module reset` returns the module to neither enabled nor disabled.

To keep the streams apart, dnf hides any ordinary package whose name matches a package from an active stream. That **modular filtering** is why a package that is in a repository can still be invisible to dnf.

The current status matters more than the details. dnf's own modularity documentation and its command reference both carry the same warning: "Modularity is deprecated, and functionality will be removed in a future release of DNF5." So treat streams as something to recognize and read on systems that use them, not as a design to build on.

**What went wrong?** The problem was real: one release, several version lines. In Fedora, the answer
didn't last. The proposal to retire modularity from Fedora Linux 39 gives its reasons without decoration:
"very few modules left in Fedora, nobody is developing modularity anymore and there is an everlasting
infrastructure problem with building modules". It offered no replacement
([Fedora change: Retire Modularity](https://fedoraproject.org/wiki/Changes/RetireModularity)).

Packagers
who want to go on shipping several versions are pointed to an older recipe, ordinary packages with
different names. The lesson's own takeaway is that a clever feature is only as good as the people who keep it running.

<details class="deeper"><summary>Going deeper: who proposed retiring modularity</summary>

The owners of the proposal to retire modularity from Fedora Linux 39 were Miro Hrončok, Martin Čurlej and Petr Písař
([Fedora change: Retire Modularity](https://fedoraproject.org/wiki/Changes/RetireModularity)).

</details>

<details class="deeper"><summary>Going deeper: hotfix repositories</summary>

A repository that must offer packages regardless of modular filtering sets `module_hotfixes=true` in its `.repo` file. dnf's modularity manual adds that such packages "do not override module packages": they only join the set dnf can choose from. If a package from your own repository seems invisible on a host with an active stream, modular filtering is one place to look.

</details>

## Language package managers: pip, npm and cargo

**The plain idea.** Every major programming language has its own package manager and its own registry, built for developers: Python has `pip` and PyPI, JavaScript has `npm` and the npm registry, and Rust has `cargo` and crates.io. They move faster than any distribution and carry far more libraries. The catch is that they and `apt` or `dnf` can both believe they own the same files.

Think of a shared kitchen. The distribution stocked the shelves and keeps a list of every jar. If a housemate swaps a jar for a different brand, the list is wrong, and the next person who follows a recipe gets a surprise. PEP 668, the Python Enhancement Proposal that addressed this, gives the real example: "it's possible to unintentionally break Fedora's `dnf` command with a `pip install` command". Running `pip uninstall` as root can also remove packages the system's package manager owns.

How can one stray library break a system tool? The Python you type at the prompt and the Python that runs
the distribution's own programs are typically the same one. Install a newer, incompatible library where
that Python looks, and the distribution's programs load it too. Installing it only for your own account
doesn't help the commands *you* run, since that folder is on the same search path ([PEP 668](https://peps.python.org/pep-0668/)).

So each tool offers three scopes: the **whole system**, **your own account**, and **one project**. The project scope is the safest, because nothing outside the project sees it.

```show
title: "Where each tool installs"
text: "Step through pip, npm and cargo, and fill in where each one puts software for the system, for your account and for one project."
simplifies: "Default locations only; each tool can be pointed elsewhere with options or environment variables. Python's X.Y stands for its version; {prefix} is npm's prefix setting, usually where Node is installed."
scene:
  type: table
  from: "PEP 668; docs.python.org venv and site; pip user guide; npm folders; cargo install"
tables:
  "where it installs":
    columns: [tool, whole system, your account, one project]
    rows:
      - [pip, "…", "…", "…"]
      - [npm, "…", "…", "…"]
      - [cargo, "…", "…", "…"]
simulate:
  - caption: "pip, whole system: a distribution that marks its Python with an EXTERNALLY-MANAGED file makes pip refuse to install into it, outside a virtual environment."
    tables: {"where it installs": {set: [[pip, "refused: EXTERNALLY-MANAGED", "…", "…"]]}}
    mark: {"where it installs": {pip: {whole system: bad}}}
  - caption: "pip, your account: --user installs under site.USER_BASE, ~/.local on Linux. pip, one project: a virtual environment, with its own site-packages folder inside it."
    tables: {"where it installs": {set: [[pip, "refused: EXTERNALLY-MANAGED", "~/.local (--user)", "venv/lib/…/site-packages"]]}}
    mark: {"where it installs": {pip: {your account: warn, one project: ok}}}
  - caption: "npm, one project: the default. Packages go into ./node_modules, and their commands into ./node_modules/.bin. npm, globally with -g: {prefix}/lib/node_modules, commands in {prefix}/bin. npm documents no separate per-user scope."
    tables: {"where it installs": {set: [[npm, "{prefix}/lib/node_modules (-g)", "(no separate scope)", "./node_modules"]]}}
    mark: {"where it installs": {npm: {whole system: warn, one project: ok}}}
  - caption: "cargo install builds a program and puts it in the bin folder of its install root: $HOME/.cargo by default, so ~/.cargo/bin. --root or CARGO_INSTALL_ROOT moves the root. A project's own libraries are pinned in its Cargo.lock."
    tables: {"where it installs": {set: [[cargo, "--root or CARGO_INSTALL_ROOT", "~/.cargo/bin (default)", "pinned in Cargo.lock"]]}}
    mark: {"where it installs": {cargo: {your account: ok, one project: ok}}}
  - caption: "The table is complete. Only the project column touches nothing the distribution owns and nothing another project uses; that is the scope to reach for first."
    mark: {"where it installs": {pip: {one project: ok}, npm: {one project: ok}, cargo: {one project: ok}}}
```

**pip and PEP 668.** The specification puts a marker file named `EXTERNALLY-MANAGED` in the Python installation's standard library directory. Before installing, an installer checks two things: is it outside a virtual environment, and is the marker there? If both are true, it exits with an error, taken from the file when the file has one. The specification's example for Debian reads:

```text
[externally-managed]
Error=To install Python packages system-wide, try apt install.
```

Why a marker file, and why in that directory? A marker lets the distribution declare that a package manager outside Python owns the installation. Its place marks the *interpreter as a whole*. Had it
been put in the system's package folder, it wouldn't clearly have covered installs into your own account,
which can break things just as well ([PEP 668, Rationale](https://peps.python.org/pep-0668/#rationale)).

The authors also say what it is not. It isn't a security boundary; it is there "to discourage
well-intended changes from unexpectedly breaking a user's environment".

The fix is a **virtual environment**. The venv documentation describes it as a folder with its own `bin` directory, a `pyvenv.cfg` file, and a `lib/pythonX.Y/site-packages` folder for its packages, isolated from the base environment by default. It is "considered as disposable": you don't put project code in it, you don't commit it to Git, and you rebuild it rather than copy it. You don't even need to activate it; running the environment's own `bin/python` is enough.

The mechanism is small. When Python starts, it looks for that configuration file next to itself
or one folder up, and if it finds one, it knows it is in an environment
([PEP 405](https://peps.python.org/pep-0405/)).

The lesson's own note on the cost: each project keeps its own copy of its libraries, and each copy needs its own updates.

```text
python3 -m venv ~/projects/report/.venv
~/projects/report/.venv/bin/python -m pip install -r requirements.txt
```

| Part | Meaning |
|---|---|
| `python3 -m venv` | runs Python's built-in `venv` module, which creates an environment |
| `~/projects/report/.venv` | the folder to create; any path works, and the project folder is the usual place |
| `.venv/bin/python -m pip` | the environment's own Python running its own pip, so packages land inside the environment |
| `install -r requirements.txt` | installs every requirement listed in that file |

The specification also expects an override, "such as `--break-system-packages`", off by default and named to sound risky. For a command-line application rather than a library, the specification suggests that distributions package `pipx`, as "a much better default for end users who want to install some Python-language software".

**npm.** `npm install` in a project folder installs its dependencies into that folder's `node_modules`, and saves packages you name to `package.json`. npm's own rule of thumb is to install locally anything your code imports, and globally (`-g`) only tools you run from the command line. To run a package's command once, `npx` uses the project's copy if there is one; otherwise it installs the package into a folder in npm's cache and runs it from there.

npm's choice to install per project has a second effect. If two of your dependencies need different
versions of the same library, npm can give each its own copy, one folder deeper, and lifts what can be
shared to the top level to limit the duplicates
([npm folders](https://docs.npmjs.com/cli/v11/configuring-npm/folders)). In the lesson's own comparison, a distribution makes the opposite bargain: one copy for everybody, so conflicts must be solved, but a security fix happens once.

**cargo.** `cargo install` builds and installs Rust programs only: the manual says only packages with executable targets can be installed. With no other setting, they land in `~/.cargo/bin`, in your account, away from the system's `/usr/bin`. Ruby's `gem install --user-install` makes the same choice: "Install in user's home directory instead of GEM_HOME."

The announcement of Rust's public registry, crates.io, stresses permanence: releases are stored so that
projects "can always build with the exact same versions years later"
([Rust blog, 2014](https://blog.rust-lang.org/2014/11/20/Cargo/)). The next section shows why that promise
matters.

<details class="deeper"><summary>Going deeper: where venv, PEP 668 and crates.io came from</summary>

**Virtual environments.** The idea is older than Python's venv module. Python programmers were already using third-party tools for it, chiefly
Ian Bicking's virtualenv. Such tools had to work around Python itself, copying the program and rebuilding
part of its start-up. In June 2011 Carl Meyer proposed building support into the language, and it arrived
in Python 3.3 ([PEP 405](https://peps.python.org/pep-0405/)).

**Who wrote PEP 668.** The authors of PEP 668
include people with Debian and Ubuntu addresses next to Python ones, so both sides had a
hand in the rule ([PEP 668](https://peps.python.org/pep-0668/)).

**Cargo and crates.io.** Cargo was designed by Carl Lerche and Yehuda Katz and, by its own account, follows the tradition of
package managers that came before it. Its public registry, crates.io, was announced on 20 November 2014,
before Rust had a stable release ([Rust blog, 2014](https://blog.rust-lang.org/2014/11/20/Cargo/)).

</details>

```quiz
question: "On a Debian server, a colleague's pip install fails with an externally-managed-environment error. They suggest adding --break-system-packages. What do you recommend for a project's libraries?"
choices:
  - text: "Create a virtual environment for the project and install there"
    correct: true
    why: "The marker only blocks installs outside a virtual environment; inside one, pip writes only to the environment's own folder."
  - text: "Use the override; the error is only a warning"
    why: "It is a deliberate refusal: installing into the system Python can replace files apt owns and break system tools."
  - text: "Run pip as root so it has permission"
    why: "Permissions were never the problem; root makes it worse, because pip can then overwrite or remove the distribution's files."
```

## Lock files and look-alike names

**The plain idea.** A project rarely names every library it needs; it names a few, and they name others. Without a record, two installs a month apart can get different versions, or different code under the same version. A **lock file** is that record: the exact version of every dependency, and often a hash of its contents.

It works like a shopping list that names the exact brand, size and batch, so whoever shops gets the same goods. The analogy stops at the hash: a hash is a fingerprint of the file itself, so a swapped file fails the check even if its label is correct.

**When a small package vanished.** On 22 March 2016 a developer, in a dispute over a package name, removed
the disputed package and 272 others from the npm registry. One of them was left-pad. Projects that had
never heard of it needed it through a chain of other packages, and npm saw hundreds of failures a minute.

Somebody published a working replacement within ten minutes, under a new version number, and errors went on, because some dependency chains asked for the exact old version. In the end npm restored that
version from a backup. The disruption lasted two and a half hours
([npm blog, 2016](https://blog.npmjs.org/post/141577284765/kik-left-pad-and-npm)).

The story shows what a lock file does and doesn't do. It records exactly what you need. It can't make a
registry keep it. npm promised to make removals harder afterwards; a team that wants certainty keeps
copies of its own.

Each ecosystem has one:

- **npm's `package-lock.json`** describes one dependency tree "such that teammates, deployments, and continuous integration are guaranteed to install exactly the same dependencies". It "is intended to be committed into source repositories".
  - Each entry records where the package was `resolved` from and an `integrity` field, a Subresource Integrity (SRI) string with a sha512 or sha1 hash.
  - `npm ci` installs exactly what the lock file says: it needs one, refuses with an error if the lock file and `package.json` disagree, and never writes to either.
- **Cargo's `Cargo.lock`** "contains exact information about your dependencies", is maintained by Cargo, and should not be edited by hand; `cargo update` writes a new one when you choose newer versions.
  - Cargo's advice: "When in doubt, check `Cargo.lock` into the version control system".
  - `cargo install` uses the lock file that ships inside a package when there is one.
- **pip's hash-checking mode** pins every requirement with `==` and lists accepted hashes with `--hash`. Hashes are required for all dependencies, because "a malicious actor could slip bad code into the installation via one of the unhashed requirements".

The release notes of pip
sum up what hash checking gains you: it "removes the need to trust the repository"
([pip changelog](https://pip.pypa.io/en/stable/news/)).

Cargo's authors describe the aim as a record of "the state of the world at the time of a successful
build". If a test fails, you then know that your change caused it, not somebody else's release. They also
warn of a false sense of security: the lock file covers your own builds, and has no effect on people who
use your package as a library ([Cargo FAQ](https://doc.rust-lang.org/cargo/faq.html)).

<details class="deeper"><summary>Going deeper: when lock files arrived</summary>

Two of the tools for locking arrived later than you might think. npm began creating its lock file automatically with version 5 ([npm blog, v5.0.0](https://blog.npmjs.org/post/161081169345/v500)). pip gained hash checking in
version 8.0, in January 2016, by taking in the features of a separate tool called peep ([pip changelog](https://pip.pypa.io/en/stable/news/)).

</details>

A requirements line in that mode looks like this, with the hash shortened here:

```text
FooProject == 1.2 --hash=sha256:<the file's hash>
```

| Part | Meaning |
|---|---|
| `FooProject` | the package's name on the index |
| `== 1.2` | exactly this version, nothing newer |
| `--hash=sha256:…` | the SHA-256 hash the downloaded file must match; a line may list several |

`pip install --require-hashes -r requirements.txt` turns the mode on explicitly; one `--hash` anywhere in the file also turns it on for the whole file.

**Look-alike names.** npm's own threats page names the attack: "typosquatting", registering "a package with a similar name to a popular package". npm says it "is able to detect typosquat attacks and block the publishing of these packages", but the defense that is always yours is to check the name you type.

That is why `npx` prints a prompt before it fetches a package that is not in your project: its documentation says the prompt exists to "prevent security and user-experience problems from mistyping package names". Answering it automatically with `--yes` removes that check.

Does anyone really fall for it? In 2016 Nikolai Tschacher, a student at the University of Hamburg, tested
it for his bachelor thesis. He uploaded harmless packages with misspelled names to the Python, Ruby and
Node.js registries, each of which reported back when it was installed. Over 17,000 distinct hosts
installed one and ran its code, about half of them with administrative rights
([Tschacher, 2016](https://incolumitas.com/data/thesis.pdf)). That second number is the one to remember
when you're about to type a language installer's command as root.

**Install scripts.** npm packages can run scripts when installed. The `ignore-scripts` setting tells npm not to run scripts from `package.json` files.

```quiz
question: "A team pins its Python dependencies with == but adds hashes only to its two direct dependencies, not to the libraries they pull in. What does the pip documentation say about that?"
choices:
  - text: "pip requires hashes for all dependencies, because one unhashed library is enough to slip in bad code"
    correct: true
    why: "Hash-checking mode protects only what it checks, so pip requires every dependency to be pinned and hashed."
  - text: "It is enough, because the direct dependencies vouch for their own libraries"
    why: "A direct dependency names its libraries by version range, not by hash, so the libraries could still be swapped."
  - text: "Hashes are unnecessary once versions are pinned with =="
    why: "A version number is a label; a hash checks the file itself, which is what protects against tampering."
```

## Deciding which source to use

Every tool in this lesson can install software, so the real question is who should keep it up to date. A distribution package gets the distribution's security updates with everything else. A project's virtual environment or `node_modules` is the project's responsibility, recorded in its lock file. A Flatpak app, as `pkg-reading-flatpak` explains, is a desktop app updated by its developer on a shared runtime.

```mermaid
flowchart TD
  Q["what is it?"] --> S{"system service<br/>or a tool other<br/>packages need?"}
  S -->|yes| D["distribution package<br/>apt or dnf"]
  S -->|no| P{"a library one<br/>project imports?"}
  P -->|yes| V["language manager<br/>in the project:<br/>venv, node_modules"]
  P -->|no| G{"a desktop app?"}
  G -->|yes| F["Flatpak"]
  G -->|no| U["a command-line tool:<br/>distribution first,<br/>else pipx or ~/.cargo/bin"]
```

Three habits follow from the scopes above. **Never install a language package into the system's own directories**; that is exactly what PEP 668 stops. **Prefer the distribution's package when it is new enough**, because it receives the distribution's fixes. **Commit the lock file** of every project, so the next install, and the next administrator, gets the same code.

```quiz
question: "A web service on a RHEL server needs a Python library the distribution doesn't package. Where should the library go?"
choices:
  - text: "Into a virtual environment that belongs to the service"
    correct: true
    why: "The service gets its library, and the system Python that dnf and other tools rely on stays untouched."
  - text: "Into the system Python with pip, since the distribution lacks it"
    why: "That writes beside dnf's own Python packages, the very mix PEP 668 warns can break dnf."
  - text: "Into ~/.local with pip --user as root"
    why: "That writes to root's own account, which isn't tied to the service, and nothing records which service needs which version."
```

## What goes wrong and how you'd see it

**A held package blocks an upgrade.** A hold works quietly, which is its danger: months later a security fix doesn't arrive and nobody remembers why. Because a hold stops automatic upgrades, a newer version of the held package is left out, and any package whose newer version depends on it may be left behind as well.

`apt-mark showhold` lists every hold, and on RHEL `dnf versionlock list` lists every lock. If `dnf list` shows a newer build that `dnf upgrade` ignores, a versionlock or an `excludepkgs` entry is the first suspect; `--disableexcludes` on a test command tells you which.

**A pin that is too strong.** A record above 1000 for a whole release lets apt downgrade packages. When an upgrade suddenly plans a downgrade, look in `/etc/apt/preferences.d/` and compare `apt-cache policy` priorities against the ranges table. A file there with the wrong extension is ignored, with a notice, so a pin that "does nothing" may simply never have been read.

**An alternative pointing at a removed program.** When a package is removed properly, its maintainer script removes its alternative and the group moves on. If someone deletes the program by hand, nothing tells the alternatives system, and the generic name points at a file that is no longer there: running `editor` fails, even though `/usr/bin/editor` itself still exists. `update-alternatives --display editor` shows where the group points; the manual adds that broken groups can be repaired with `--force --all`. On RHEL, the same check is `alternatives --display`.

**pip breaks a system tool.** Files from `pip install` replace or shadow a library that a system tool written in Python needs, and the tool can stop working. PEP 668's own example of this is dnf. On a distribution that ships the `EXTERNALLY-MANAGED` marker, pip refuses before any damage is done. If someone forced the install anyway, `pip list` run with the system Python shows packages the distribution doesn't know, and the repair is to remove what pip added and reinstall the affected distribution packages with `apt` or `dnf`.

**A project installs something different.** A build that worked last week fails, and the code didn't change. Without a lock file, a dependency moved to a newer version. With npm, `npm ci` refuses to run if the lock file and `package.json` disagree, which turns a silent change into a visible error.

## Summary

- A hold or a dnf versionlock keeps one package at a version. It also keeps that version's security holes, so somebody has to remember to lift it.
- When several repositories offer a package, apt installs the version with the highest priority, and the newest one if priorities tie.
- A pin priority over 1000 allows a downgrade, and a negative one forbids a version.
- The alternatives system lets one generic name, such as editor, point at one of several installed programs. In manual mode it keeps the administrator's choice; in automatic mode the highest priority wins.
- Modularity offered several version lines of one program in one repository. It is deprecated, so recognize it, but don't build on it.
- A language package manager is safest inside one project, where nothing it writes belongs to the distribution or to another project.
- A lock file records exact versions, and often hashes, so every install gets the same code. It can't tell you whether the package you named was the right one.
- Choose a source by asking who will keep the software up to date.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hold | A mark that stops automatic installs, upgrades and removals of a package | Holding a version |
| versionlock | A dnf plugin that keeps a package at one version by excluding all others | Holding a version |
| Pin priority | The number that decides which available version apt prefers | Pinning |
| Candidate version | The version apt would install now | Pinning |
| Generic name | The name programs call, such as editor, which leads to the chosen program | One command, several programs |
| Automatic and manual mode | Whether the highest priority or the administrator decides where the name points | One command, several programs |
| Module stream | A named set of packages for one version line of a program | Module streams in dnf |
| Registry | The server that holds one language's packages, such as PyPI or crates.io | Concepts for this lesson |
| Virtual environment | A folder with its own Python packages, isolated from the system's | Language package managers |
| Externally managed marker | A file that tells pip another package manager owns this Python | Language package managers |
| Lock file | A record of the exact version of every dependency, often with its hash | Lock files |
| Typosquatting | Publishing a package under a name that looks like a popular one | Lock files |

## Check your understanding

1. A colleague asks you to "make sure apt never installs anything from the vendor's second repository unless we name the package". Which tool fits, and roughly what does it say?

   <details class="deeper"><summary>Answer</summary>

   A preferences record for every package from that repository, with a low priority. Between 1 and 99 lets apt use the repository only for packages that have no installed version and no higher-priority source; a negative priority forbids it completely. A hold would not help: it freezes one installed package, not a repository.

   </details>

2. How would you find out which program actually runs when a script calls `editor`, and whether an administrator chose it?

   <details class="deeper"><summary>Answer</summary>

   Follow the chain: `/usr/bin/editor` points at `/etc/alternatives/editor`, which points at the program. `update-alternatives --display editor` shows the current target and the mode; manual mode means someone chose it, automatic means the highest priority won.

   </details>

3. Why does pip refuse to install into the system Python on many distributions, yet work inside a virtual environment on the same machine?

   <details class="deeper"><summary>Answer</summary>

   The distribution placed an `EXTERNALLY-MANAGED` marker in the system Python's standard library directory. PEP 668 tells installers to refuse only when that marker exists and they are outside a virtual environment. Inside one, pip writes only to the environment's own folder, so nothing the distribution owns can change.

   </details>

4. `dnf list` shows a newer version of a package, but `dnf upgrade` never installs it. Where do you look, and how do you confirm?

   <details class="deeper"><summary>Answer</summary>

   A versionlock (`dnf versionlock list`) or an `excludepkgs` entry in `/etc/dnf/dnf.conf` or the repository's file. versionlock doesn't apply to listing commands, which is why the version shows. Running a test command with `--disableexcludes` shows whether an exclude is the cause.

   </details>

5. A project's lock file is committed, with hashes. What does that protect against, and what does it not?

   <details class="deeper"><summary>Answer</summary>

   It protects against a dependency silently changing version, and against a downloaded file being swapped, since the hash wouldn't match. It does not check that the packages were trustworthy when they were locked: a mistyped, look-alike package locked by mistake is locked just as faithfully. Names still need checking when a dependency is added.

   </details>

## Where you'll see this

- `pkg-primer`: packages, repositories and the solver that holds and pins steer.
- `pkg-debian-apt`: you hold `jq` and watch apt refuse to remove it.
- `pkg-debian-repositories`: adding a second, signed repository, the situation pinning is for.
- `pkg-rpm-dnf`: dnf transactions, the operations versionlock and excludes apply to.
- `pkg-rpm-repositories`: `.repo` files, where a per-repository `excludepkgs` goes.
- `pkg-libraries`: shared libraries, the files a stray language install can shadow.
- `pkg-reading-flatpak`: the third source in the decision above, for desktop apps.
- `pkg-troubleshooting`: a method for package tickets, using the same questions.
- `bash-reading-python`: when a task belongs in a Python script, and how such scripts are run.
- `py-primer`: a virtual environment in practice, on the Python labs' controller.

## Reference

- [apt-mark(8)](https://manpages.debian.org/trixie/apt/apt-mark.8.en.html): `hold`, `unhold`, `showhold`, auto and manual marks (Holding a version)
- [apt_preferences(5)](https://manpages.debian.org/trixie/apt/apt_preferences.5.en.html): default priorities, NotAutomatic and ButAutomaticUpgrades, the selection rule, priority ranges, `Pin: release` keywords, version pins, file names in `preferences.d`, `Explanation:` (Pinning, What goes wrong)
- [apt-cache(8)](https://manpages.debian.org/trixie/apt/apt-cache.8.en.html): `apt-cache policy` (Pinning)
- [update-alternatives(1)](https://manpages.debian.org/trixie/dpkg/update-alternatives.1.en.html): generic names, `/etc/alternatives`, link groups, master and slave links, automatic and manual mode, maintainer scripts, `--display`, `--config`, `--auto`, `--set`, `--install`, `--remove`, the `--query editor` example (The alternatives system, What goes wrong)
- [alternatives(8), on ManKier](https://www.mankier.com/8/alternatives): the RHEL reimplementation, `/var/lib/alternatives`, leader and follower links, its commands (The alternatives system)
- [dnf-plugins-core: versionlock](https://dnf-plugins-core.readthedocs.io/en/latest/versionlock.html): `add`, `list`, `delete`, `clear`, the `locklist` setting, no effect on non-transactional commands (Holding a version, What goes wrong)
- [dnf configuration reference](https://dnf.readthedocs.io/en/latest/conf_ref.html): `/etc/dnf/dnf.conf`, `excludepkgs` with globs, in `[main]` or a repository (Holding a version)
- [dnf command reference](https://dnf.readthedocs.io/en/latest/command_ref.html): `--disableexcludes`, the module command, module specs and profiles, the deprecation warning (Holding a version, Module streams)
- [dnf modularity](https://dnf.readthedocs.io/en/latest/modularity.html) and [dnf4.modularity(7)](https://man7.org/linux/man-pages/man7/dnf4.modularity.7.html): streams, active streams, modular filtering, `module_hotfixes`, deprecation in DNF5 (Module streams)
- [PEP 668](https://peps.python.org/pep-0668/): the conflict with system package managers, the dnf example, the marker and the installer check, its authors (Language package managers, What goes wrong)
- [Externally managed environments specification](https://packaging.python.org/en/latest/specifications/externally-managed-environments/): the marker's contents and Debian example, the override, pipx, separate distribution and local directories (Language package managers)
- [Python documentation, venv](https://docs.python.org/3/library/venv.html): layout, isolation, disposable environments, no activation needed, `--system-site-packages` (Language package managers)
- [Python documentation, site](https://docs.python.org/3/library/site.html): `site.USER_BASE` and `site.USER_SITE` defaults (Language package managers)
- [pip user guide](https://pip.pypa.io/en/stable/user_guide/): `--user` installs, requirements files (Language package managers)
- [pip, secure installs](https://pip.pypa.io/en/stable/topics/secure-installs/): hash-checking mode, `--require-hashes`, hashes for all dependencies (Lock files)
- [npm folders](https://docs.npmjs.com/cli/v11/configuring-npm/folders): local `node_modules`, `.bin`, global prefix, local or global (Language package managers)
- [npm install](https://docs.npmjs.com/cli/v11/commands/npm-install): local installs, saving to `package.json`, `-g`, `ignore-scripts` (Language package managers, Lock files)
- [npm package-lock.json](https://docs.npmjs.com/cli/v11/configuring-npm/package-lock-json) and [npm ci](https://docs.npmjs.com/cli/v11/commands/npm-ci): exact trees, `resolved` and `integrity`, committing the file, strict installs (Lock files, What goes wrong)
- [npx](https://docs.npmjs.com/cli/v11/commands/npx): local or cached packages, the prompt against mistyped names (Language package managers, Lock files)
- [npm, threats and mitigations](https://docs.npmjs.com/threats-and-mitigations): typosquatting (Lock files)
- [cargo install](https://doc.rust-lang.org/cargo/commands/cargo-install.html): binaries only, the install root and `~/.cargo/bin`, crates.io, the packaged `Cargo.lock` (Language package managers, Lock files)
- [Cargo.toml vs Cargo.lock](https://doc.rust-lang.org/cargo/guide/cargo-toml-vs-cargo-lock.html): what the lock file holds, `cargo update`, committing it (Lock files)
- [RubyGems command reference](https://guides.rubygems.org/command-reference/): `gem install --user-install` (Language package managers)
- [Fedora change: Retire Modularity](https://fedoraproject.org/wiki/Changes/RetireModularity), Fedora Project Wiki: why Fedora stopped building modules from release 39 (Module streams)
- Carl Meyer, [PEP 405, Python Virtual Environments](https://peps.python.org/pep-0405/), 2011: virtualenv, its drawbacks, and how Python recognizes an environment (Language package managers)
- [Cargo: Rust's community crate host](https://blog.rust-lang.org/2014/11/20/Cargo/), Rust Blog, 20 November 2014: Cargo's designers and the purpose of crates.io (Language package managers)
- [kik, left-pad, and npm](https://blog.npmjs.org/post/141577284765/kik-left-pad-and-npm), npm Blog, 23 March 2016: the left-pad disruption (Lock files)
- [v5.0.0](https://blog.npmjs.org/post/161081169345/v500), npm Blog: lock files created automatically (Lock files)
- [pip changelog](https://pip.pypa.io/en/stable/news/), version 8.0.0, 19 January 2016: hash checking, taken over from peep (Lock files)
- [Cargo FAQ](https://doc.rust-lang.org/cargo/faq.html), The Cargo Book: what a lock file is for, and its limits (Lock files)
- Nikolai Philipp Tschacher, ["Typosquatting in Programming Language Package Managers"](https://incolumitas.com/data/thesis.pdf), bachelor thesis, University of Hamburg, 2016: the experiment with misspelled packages (Lock files)
