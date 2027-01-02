# Flatpak and other ways to ship software

## Introduction

**The problem.** In `pkg-primer`, you met distribution packages: software built by your distribution's packagers against
shared system libraries and installed with `apt` or `dnf`. That model has one awkward catch. Suppose an
app developer wants to reach users on Debian, Fedora, and a dozen other distributions. They have to wait
for each distribution to package the app, on its own schedule and with its own library versions.

Three projects try to cut that knot by letting developers ship one build that runs everywhere:
**Flatpak**, **Snap**, and **AppImage**. This lesson explains how each one works, what it costs, and
when an administrator should reach for one instead of `apt` or `dnf`. There is nothing to run here; the
ideas are the point.

```mermaid
flowchart TD
  D["app developer<br/>(one build)"] --> F["Flatpak<br/>remote, e.g. Flathub"]
  D --> S["Snap<br/>Snap Store"]
  D --> A["AppImage<br/>one file to download"]
  F --> U["any Linux distribution"]
  S --> U
  A --> U
  P["distribution packagers<br/>(one build per distribution)"] --> R["apt or dnf repository"] --> U
```

**Why it was built.** Picture the team behind LibreOffice, the free office suite, wanting to offer one download that works for every Linux user. Distribution packages reach users only on each distribution's schedule. So they built one binary themselves, and compiled it on a very old Linux version, so that it would keep running on the newer systems that came after (forward compatibility). Michael Meeks, a director of The Document Foundation, called the result "some horrible compromises": an up-to-date office suite built on an out-of-date base.

**Where Flatpak came from.** In the summer of 2007 Alexander Larsson, who later led Flatpak, had been playing with Klik, a system that
packed an app into a single image file. He liked the idea and not the details, so that August he released
his own version, Glick. It relied on "weird hacks", and fell back on the host's libraries for anything not
bundled.

Around 2011, Linux namespaces (which give a process its own view of the system) allowed a cleaner
second version. One problem stayed: an app still used the host's core libraries, so it "would sometimes
work on one distro, but not another"
([Larsson, 2018](https://blogs.gnome.org/alexl/2018/06/20/flatpak-a-history/)).

The missing pieces came together around 2013, partly in discussions at a developer meeting in Brussels:
runtimes, sandboxing and portals. Read as answers (the lesson's own reading), they make sense of the design.
Runtimes address the core library problem that Glick 2 left open. Sandboxing limits what a downloaded app
can do, and portals let a sandboxed app reach the host in a controlled way. The name Flatpak arrived with version 0.6.0 in May 2016
([Larsson, 2018](https://blogs.gnome.org/alexl/2018/06/20/flatpak-a-history/)).

Flatpak, first called xdg-app, was announced as generally available on 21 June 2016, led by Alexander Larsson of Red Hat. In the launch announcement he said Linux developers had always been prevented from having a direct relationship with their users.

**The decision.** Flatpak answered with a decision: **give apps a stable base of their own: build once against a shared runtime, bundle any other libraries the app needs, and run it in a sandbox, apart from the host's own libraries**. That is why this lesson's pieces are remotes, runtimes and a sandbox, rather than one more package format.

**Where this lesson fits.** This reading follows `pkg-libraries` in the *Installing software* module, and `pkg-reading-language-packages` comes next. The first section's card compares the three ways side by side. Snap and AppImage get a section each, and the last section says when to use which.

## Before you start

- **pkg-primer**: what a package, a repository and a dependency are, what a solver does, and why distributions share libraries instead of bundling them.
- **Linux basics**: files, directories and links, and the difference between an ordinary user and root.

## Flatpak's pieces: remotes, refs and runtimes

Flatpak's own documentation calls it "a framework for distributing desktop applications across various
Linux distributions". It brings its own versions of repositories, dependencies, and storage, sitting side
by side with `apt` or `dnf`.

```show
title: "Three ways to reach every Linux user"
text: "Step through how an app like LibreOffice reached Linux users before Flatpak, and what Flatpak changed."
simplifies: "Three rows from the lesson's opening and the Flatpak launch announcement of June 2016; Snap and AppImage, which come later in this lesson, are left out."
stage:
  nodes:
    dev: {at: [40, 230], kind: host, label: the LibreOffice team}
    distro: {at: [280, 30], kind: server, label: a distribution}
    users: {at: [520, 230], kind: host, label: Linux users}
  links: [dev-distro, distro-users, dev-users]
tables:
  "one app, every distribution":
    columns: [route, who builds it, built against, the catch]
    rows: []
simulate:
  - caption: "Distribution packages: each distribution's packagers build the app, against their own libraries, on their own schedule."
    send: [{path: [dev, distro, users], label: a distribution package}]
    ports: {distro:users: {text: its own schedule, tone: warn}}
    tables: {"one app, every distribution": {set: [[distribution packages, each distribution's packagers, that distribution's libraries, each distribution's schedule]]}}
  - caption: "A vendor's own binary: to run everywhere, LibreOffice built on an ancient Linux version, which Michael Meeks called some horrible compromises (Flatpak announcement, 2016)."
    send: [{from: dev, to: users, label: one binary for all}]
    ports: {users:dev: {text: ancient base, tone: bad}}
    tables: {"one app, every distribution": {set: [[one vendor binary, the developer, an ancient Linux version, horrible compromises]]}}
  - caption: "In the end, Flatpak (June 2016): the developer builds once against a stable runtime, bundles the rest, and the app runs sandboxed on any distribution with Flatpak."
    send: [{from: dev, to: users, label: app + runtime, color: "#2b8a3e"}]
    ports: {users:dev: {text: sandboxed, tone: ok}}
    tables: {"one app, every distribution": {set: [[Flatpak, "the developer, once", a runtime + bundled libraries, "a sandbox, its own libraries"]]}}
```

**Remotes** are Flatpak's repositories. A host can use any number of them. You add a remote by name and
address, usually from a small `.flatpakrepo` file published by the remote (Flatpak, "Using Flatpak").

The
best-known remote is **Flathub**, an app store for Linux run by an open source community. Independent
developers publish apps there, and Flathub marks apps whose publisher it has verified as the real
developer. You can even filter a remote so a host sees only a subset, such as verified apps alone (Flathub
documentation, "Installation").

Why does a system where anybody can host apps need one big store? Being decentralized is a principle for
Flatpak: anyone can run a remote, on equal terms with everyone else.

Alexander Larsson, who led the project, admits that this made for "a
poor initial experience". Users couldn't find apps, and developers had to maintain a repository of their
own. Flathub was started to solve that, as a single repository where you can find most apps
([Larsson, 2018](https://blogs.gnome.org/alexl/2018/06/20/flatpak-a-history/)). The principle still
matters to an administrator, because a company can run its own remote and never touch Flathub.

Every app and runtime has an **identifier** in reverse domain-name style, such as `org.gimp.GIMP`: the
developer's domain backwards, followed by the app's name. Flatpak names one exact build with a **ref**,
written `(app|runtime)/ID/ARCH/BRANCH` (Flatpak command reference):

* the **kind**: `app` or `runtime`,
* the **identifier**: such as `org.gimp.GIMP`,
* the **architecture**: the processor family, such as `x86_64` or `aarch64`,
* the **branch**: the release line, such as `stable`, or a runtime's version number.

So `app/org.gimp.GIMP/x86_64/stable` names the stable build of that image editor for 64-bit x86 computers.
In practice, you rarely type a full ref; Flatpak fills in the parts you leave out.

Why such a long name? The sources don't say, so this is the lesson's own reasoning. Two developers may both
write an app called Notes. A domain name already belongs to somebody, so building on it could keep the two
apart without a central clerk handing out names. The other parts of the ref separate builds: without the
architecture and the branch, one app name could mean several different sets of files.

A **runtime** is the shared base of libraries that an app runs on. Flatpak's documentation says runtimes
"provide the basic dependencies used by applications". Every app is built against exactly one runtime,
which Flatpak installs automatically alongside the app. The foundation is the **Freedesktop** runtime,
which supplies essential libraries, the graphics stack, and a toolchain. Two desktop runtimes—`org.gnome.Platform`
and `org.kde.Platform`—build on top of it.

Larsson says the split between apps and runtimes lets apps be portable between distributions, while still
limiting duplication between apps and allowing security updates
([Larsson, 2018](https://blogs.gnome.org/alexl/2018/06/20/flatpak-a-history/)). The lesson's own reading is
that this sits between two extremes: apps that use the host's libraries work only where those libraries
match, and apps that carry everything repeat the same libraries on your disk.

The cost, again the lesson's
own reasoning, is a second base system on the host, next to the distribution's own, with its own release
dates to keep an eye on.

A new major Freedesktop version arrives every August and stays supported for two years. Each runtime has a
matching **Software Development Kit (SDK)**, such as `org.freedesktop.Sdk`, which developers use to build
apps against that runtime (Flatpak, "Available runtimes"). Multiple runtimes, and multiple versions of the
same runtime, can sit side by side on one host. Anything an app needs beyond its runtime is **bundled**
inside the app itself.

By default, Flatpak installs **system-wide** into `/var/lib/flatpak`, making apps available to every user
on the host. Passing `--user` to a `flatpak` command switches it to a per-user installation under
`~/.local/share/flatpak`, so the app is available only to your own account (Flatpak, "Using Flatpak" and
the command reference).

```show
title: "Installing an app pulls in its runtime"
text: "Step through installing an image editor from Flathub on a host that has no Flatpak apps yet."
simplifies: "One app and one runtime; real installs also fetch extensions such as translations and graphics drivers."
stage:
  nodes:
    you: {at: [40, 130], icon: "⌨", label: you}
    flatpak: {at: [270, 130], icon: "🧮", label: flatpak}
    flathub: {at: [500, 40], kind: cloud, label: Flathub remote}
    store: {at: [500, 230], icon: "🗂", label: /var/lib/flatpak}
  links:
    - you-flatpak
    - flatpak-flathub
    - flatpak-store
tables:
  "installed refs":
    columns: [ref, state]
    rows:
      - ["app/org.gimp.GIMP/x86_64/stable", "…"]
      - ["runtime/org.gnome.Platform/x86_64/…", "…"]
simulate:
  - caption: "You ask for org.gimp.GIMP from the flathub remote. flatpak reads the remote's metadata and finds the ref."
    send: [{from: you, to: flatpak, label: install GIMP, color: "#1c7ed6"}]
  - caption: "The app's metadata names the runtime it was built against. It isn't installed, so flatpak adds it to the plan."
    send: [{from: flathub, to: flatpak, label: needs runtime, color: "#1c7ed6"}]
  - caption: "flatpak downloads the runtime first, then the app, into the system-wide installation."
    send: [{path: [flathub, flatpak, store], label: "runtime, app", color: "#2b8a3e"}]
    tables: {"installed refs": {set: [["app/org.gimp.GIMP/x86_64/stable", installed], ["runtime/org.gnome.Platform/x86_64/…", installed]]}}
  - caption: "A second app built on the same runtime version would reuse it: only the app itself is downloaded."
    ports: {store:flatpak: {text: runtime shared, tone: ok}}
```

```quiz
question: "What does the branch part of a Flatpak ref such as app/org.gimp.GIMP/x86_64/stable tell you?"
choices:
  - text: "Which line of releases you get, such as stable, or a runtime's version"
    correct: true
    why: "The ref is kind, identifier, architecture and branch; the branch picks the release line."
  - text: "Which remote the app came from"
    why: "The remote is separate from the ref; the same ref can come from different remotes."
  - text: "Which distribution the app was built for"
    why: "A Flatpak app is built against a runtime, not against a distribution."
```

## How Flatpak stores apps: OSTree

Flatpak does not store apps as package archives. Instead, it builds on **OSTree**, a system for versioning
and distributing binary files much as Git versions source code. Each app, runtime, and extension is a
branch in an OSTree repository, named by its ref.

When you install an app, Flatpak pulls its ref into a local OSTree repository on your host. It then builds
the files you run using **hard links** into that repository—multiple directory entries pointing to one
stored file on disk. As a result, "the same file that belongs to multiple applications (or runtimes) is
only stored once" (Flatpak, "Under the hood"). Even if two apps bundle the same library, or two runtime
versions share most of their files, the disk holds just one copy.

This design also keeps updates small. Like Git, Flatpak downloads only the parts that changed between
versions (Flatpak, "Basic concepts"). Because every version is tracked, you can also roll back to an
earlier commit if an update breaks something.

The idea underneath is to name a file by its contents rather than by its place. OSTree computes a checksum
of each file and stores it under that checksum, so two identical files get the same name and are stored
once, without anyone having to look for duplicates. Its authors sum the project up as "git for operating
system binaries", and say that an upgrade costs disk space in proportion to the *new* files only
([OSTree introduction](https://ostreedev.github.io/ostree/introduction/)).

The catch is that the files should not be edited in place. OSTree's deployments are made of hardlinks into
the repository, so one stored file can appear in several places; the lesson's own inference is that a change
through one name would change it for all. OSTree emphasizes keeping the operating system's content read-only
and ships code to make a read-only mount that prevents inadvertent corruption
([OSTree introduction](https://ostreedev.github.io/ostree/introduction/)).

```show
title: "The same file is stored once"
text: "Two apps that ship one identical library file, installed from a remote, then an update of one of them, run for real."
simplifies: "The remote is a small local repository built into PYITE's Linux image: a runtime that is one shell and two tiny apps, A and B, that each ship the same libpng file. A real remote's update also refreshes its catalog data, which updating one app by name leaves out."
scene: {type: terminal, host: "root@linux: /root", prompt: "#", from: "pyite/linux dev build: Flatpak 1.16.6 and the image's offline repository (Dec 22 run)"}
simulate:
  - caption: "The remote pyite was added with flatpak remote-add. remote-ls shows what it offers: app A, app B and the runtime they both run on. Nothing is installed yet."
    run:
      cmd: flatpak remote-ls pyite
      out: |
        AppA	org.pyite.AppA		stable
        AppB	org.pyite.AppB		stable
        pyite platform	org.pyite.Platform		1
      hl: {"org.pyite.Platform": info}
  - caption: "Installing app A pulls the runtime it needs, then the app itself, into the local OSTree repository."
    run:
      cmd: flatpak install -y --noninteractive pyite org.pyite.AppA
      out: |
        Installing runtime/org.pyite.Platform/aarch64/1
        Installing app/org.pyite.AppA/aarch64/stable
      hl: {"runtime/org.pyite.Platform/aarch64/1": info}
  - caption: "The repository now stores 5 files: the runtime's shell and metadata, and app A's program, metadata and libpng file."
    run:
      cmd: ls /var/lib/flatpak/repo/objects/*/*.file | wc -l
      out: "5"
      hl: {"5": info}
  - caption: "Installing app B needs no runtime: it is already there. Only the app is pulled."
    run:
      cmd: flatpak install -y --noninteractive pyite org.pyite.AppB
      out: Installing app/org.pyite.AppB/aarch64/stable
  - caption: "7 files: B added its own program and metadata, 2 files. Its libpng file is byte for byte the one already stored, so it isn't stored again."
    run:
      cmd: ls /var/lib/flatpak/repo/objects/*/*.file | wc -l
      out: "7"
      hl: {"7": ok}
  - run:
      cmd: cd /var/lib/flatpak/app
    caption: "Each app's files live in its own folder under /var/lib/flatpak/app."
  - caption: "Both apps' libpng is the same inode, the same file on disk, with 3 links: the copy in the repository and one name in each app's folder."
    run:
      cmd: stat -c "%h links, inode %i  %n" org.pyite.App*/current/active/files/lib/libpng*
      out: |
        3 links, inode 2448970  org.pyite.AppA/current/active/files/lib/libpng16.so.16.48.0
        3 links, inode 2448970  org.pyite.AppB/current/active/files/lib/libpng16.so.16.48.0
      hl: {"inode 2448970": ok, "3 links": ok}
  - caption: "App A runs, in its sandbox, on the runtime's shell."
    run:
      cmd: flatpak run org.pyite.AppA
      out: app A, version 1
  - caption: "pyite-flatpak-repo update-a publishes version 2 of app A on the remote: only its program changes."
    run:
      cmd: pyite-flatpak-repo update-a
  - run:
      cmd: flatpak update -y --noninteractive org.pyite.AppA
      out: Updating app/org.pyite.AppA/aarch64/stable
    caption: "The update pulls only what changed: app A's new program."
  - caption: "Still 7 files. The new program is one file in, and the old one, which nothing uses any more, is deleted from the repository."
    run:
      cmd: ls /var/lib/flatpak/repo/objects/*/*.file | wc -l
      out: "7"
      hl: {"7": ok}
  - caption: "App A is now version 2, and libpng didn't move: stat still gives inode 2448970 with 3 links. Two apps, one copy of the shared file, and an update of one small file."
    run:
      cmd: flatpak run org.pyite.AppA
      out: app A, version 2
      hl: {"version 2": ok}
```

## The sandbox: what an app may reach

A program from a distribution package runs with all the permissions of the user who launched it. It can
read every file in your home directory. Flatpak runs each app in a **sandbox** instead—an isolated
environment where, by default, the app reaches only its own files (Flatpak, "Basic concepts").

Inside the sandbox, the app sees its runtime's filesystem plus its own files under `/app` (Flatpak,
"Requirements & conventions"). By default, it gets "extremely limited access to the host environment"
(Flatpak, "Sandbox permissions"). It has no network access, no devices beyond basics like `/dev/null`, and
no view of other processes.

The kernel restricts which system calls (requests to the operating system) it
can make. It cannot reach the X Window System display, has only limited access to the desktop session's
message bus (the channel desktop programs use to talk to each other), and can write only to its own per-app folder under `~/.var/app/<app-id>/`.

Flatpak builds this sandbox using **bubblewrap**, a low-level sandboxing tool that does not require root
privileges. Bubblewrap relies on Linux kernel features—chiefly **namespaces** (giving each sandbox its own
view of mounts, processes, and other resources) and **seccomp** filters that block disallowed system calls
(Flatpak, "Under the hood").

Why not use an ordinary container tool? Bubblewrap's authors give a blunt answer. Tools such as Docker are
made for administrators, and are "not suitable to give to unprivileged users", because it is trivial to
turn that access into full root on the host. A desktop user must be able to start an app without being
handed the keys to the machine. Bubblewrap uses user namespaces to do that, and switches off the usual way
of gaining privileges inside.

It also deliberately has no opinion on what is safe. It is "not a complete, ready-made sandbox with a
specific security policy", and the protection depends entirely on the arguments it is started with
([bubblewrap README](https://raw.githubusercontent.com/containers/bubblewrap/main/README.md)). In a
Flatpak those arguments come from the app's permissions. So an app that asks for your whole home directory
is still technically in a sandbox, but one with the door open. Read the permissions, not the label.

An app that needs more than this bare minimum gets access in two ways:

* **Static permissions:** declared by the developer at build time and shown to you before you install.
  Flatpak expresses them as permission flags:
  * `--share=network` — grants network access.
  * `--socket=wayland` — grants access to the Wayland display server socket so the app can draw windows.
  * `--device=dri` — grants access to graphics acceleration hardware.
  * `--filesystem=<target>` — grants access to host folders, where `<target>` can be `home` (your home
    directory), `host` (the host filesystem), `xdg-download` (your Downloads folder), or a specific path,
    optionally followed by `:ro` for read-only access.

  Flatpak's documentation advises developers to keep static file access as narrow as possible.
* **Portals:** a safe bridge between a sandboxed app and the host desktop (Flatpak, "Sandbox permissions").
  The clearest example is the file chooser. The app asks the portal for a file, the host shows you its own
  file dialog, and only the exact file you pick is handed into the sandbox. Printing, notifications,
  opening links, and screenshots work the same way.

The two ways differ in *who* decides and *when*. A static permission is granted once, before you have seen
what the app does, and it covers everything of its kind. A portal asks at the moment of need, and your own
click in the host's dialog is the permission. The app never has to see the rest of the folder. Portals can
be used by any app, sandboxed or not
([Desktop Portal documentation](https://flatpak.github.io/xdg-desktop-portal/docs/)).

What they need is
cooperation: an app has to be written, or use a toolkit written, to ask the portal instead of opening
files directly.

As the administrator, you always have the final say. To inspect what permissions an installed app currently
holds, you run `flatpak info --show-permissions` (where `info` queries an installed app and
`--show-permissions` prints its active sandbox permissions). To grant an app more or less access than its
developer requested, you use `flatpak override`:

* `--filesystem=<target>` — adds access to a host folder.
* `--nofilesystem=<target>` — removes a folder permission the app requested.
* `--reset` — clears your custom overrides and returns the app to its defaults.
* `--user` — applies the override only to your own user account instead of the system-wide installation.

(Flatpak command reference.) If you prefer a graphical interface, **Flatseal** is a popular separate tool
(maintained by an independent developer, not the Flatpak project) for reviewing and changing those same
permissions.

```show
title: "A file reaches the app through a portal"
text: "Step through a sandboxed editor opening one document, then an administrator widening its access."
simplifies: "One app, one file; the portal also remembers what you granted, and the display and message bus are not shown."
stage:
  nodes:
    app: {at: [60, 130], icon: "🖼", label: editor (sandboxed)}
    portal: {at: [300, 130], icon: "🚪", label: file chooser portal}
    you: {at: [300, 290], icon: "👤", label: you}
    home: {at: [560, 130], icon: "🏠", label: "~/Documents"}
  links:
    - app-portal
    - portal-you
    - portal-home
    - app-home
tables:
  "what the editor can see":
    columns: [place, access]
    rows:
      - ["~/Documents", "none"]
      - [report.odt, "none"]
simulate:
  - caption: "The editor tries to read ~/Documents itself. It has no --filesystem permission, so the sandbox hides it."
    send: [{from: app, to: home, label: "read?", color: "#e03131", drop: "not in sandbox"}]
  - caption: "It asks the file chooser portal instead. The host, not the app, shows you the dialog."
    send: [{from: app, to: portal, label: open a file, color: "#1c7ed6"}, {from: portal, to: you, label: dialog, color: "#1c7ed6"}]
  - caption: "You pick report.odt. Only that one file is handed into the sandbox."
    send: [{path: [home, portal, app], label: report.odt, color: "#2b8a3e"}]
    tables: {"what the editor can see": {set: [[report.odt, "this file only"]]}}
  - caption: "An administrator runs flatpak override with --filesystem for ~/Documents. Now the editor sees the whole folder directly, with no dialog."
    ports: {app:home: {text: override, tone: warn}}
    tables: {"what the editor can see": {set: [["~/Documents", "read and write"]]}}
  - caption: "Through the portal, the editor got one file because you picked it. The override opened the whole folder, every time, without asking you. Grant the narrowest access that works, and use flatpak override --reset to take it back."
```

```quiz
question: "A Flatpak app asks the file chooser portal for a file and you pick one. What can the app read?"
choices:
  - text: "That one file, handed in by the portal"
    correct: true
    why: "Portals give access to exactly what you choose, without a static permission for the folder."
  - text: "Your whole home directory, because it now has file access"
    why: "That needs a static --filesystem=home permission or an override; the portal grants only the chosen file."
  - text: "Nothing, because sandboxed apps can never read host files"
    why: "They can, through portals or through permissions you or the developer grant."
```

## Snap in brief

**Snap** solves the same cross-distribution problem with different machinery. Its documentation describes
snaps as "self-contained application packages that work across different Linux distributions". Both snap
and its build tool, Snapcraft, are part of the Ubuntu ecosystem. A background service called **snapd**
handles installation, confinement, and updates, fetching packages from the **Snap Store** (snap
documentation).

Canonical, the company that designed the format, presented snaps in 2016 as a universal package for many
distributions. Its announcement covers servers and small devices as well as desktops, a wider aim than
Flatpak's desktop apps
([Canonical, 2016](https://ubuntu.com/blog/universal-snap-packages-launch-on-multiple-linux-distros)).

<details class="deeper"><summary>Going deeper: how Snap came about</summary>

Snap was first used only on Ubuntu Core, an Ubuntu made entirely of snaps
([Wikipedia, Snap](https://en.wikipedia.org/wiki/Snap_(software))). On 14 June 2016, one week before the
Flatpak announcement, Canonical, the company that designed the format, presented snaps as a universal
package for many distributions. Mark Shuttleworth described the problem from the vendors' side: most of
them "target Ubuntu because of its popularity", and snaps would bring those apps to every Linux system
([Canonical, 2016](https://ubuntu.com/blog/universal-snap-packages-launch-on-multiple-linux-distros)).

</details>

**A snap is one SquashFS file**—a compressed, read-only filesystem image paired with metadata telling the
system how to run it. Once installed, it is mounted read-only at `/snap/<name>/<revision>/`. Because the
image cannot be modified in place, a snap is either present exactly as built or not present at all (snap
documentation, "The snap format"). Each new build gets its own **revision** number.

**Channels** choose which release line you follow, written `track/risk/branch`. The track defaults to
`latest`. The **risk** is `stable`, `candidate`, `beta`, or `edge` (in order of decreasing stability), and
a standard install follows `latest/stable`. If your chosen risk level has no published build, snap falls
back to the closest more stable level that does (snap documentation, "Channels and tracks").

**Snaps update themselves.** By default, `snapd` checks for new revisions four times a day in an automatic
**refresh**. An administrator can restrict refreshes to specific time windows using the `refresh.timer`
setting, or postpone them with `snap refresh --hold` (`snap` is the command-line tool, `refresh` manages
updates, and `--hold` pauses automatic refreshes; snap documentation, "Manage updates"). Automatic updates
are convenient on a desktop, but require planning on a server.

Canonical's announcement says updated snaps are delivered automatically, improving the flow of features and
fixes. The lesson's own observation is that the publisher, not you, then chooses when the software on your
machine changes. The way back is built in: the system keeps earlier revisions of a snap (two on a classic
Ubuntu system by default), and snap revert returns to the previous one
([snap documentation, Manage updates](https://snapcraft.io/docs/how-to-guides/manage-snaps/manage-updates/)).

**Confinement** is snap's sandbox, offered at three levels (snap documentation, "Snap confinement"; Ubuntu
security documentation):

* **strict** (the default): the snap runs isolated behind AppArmor profiles (a Linux security system that
  restricts which files and actions a program may access), seccomp filters, and its own mount namespace.
  - To reach anything outside the sandbox, it connects through **interfaces**—named links joining a snap's
    plug to a matching slot on the host system or another snap.
* **classic**: no isolation, giving the snap the same system access as a traditional package. Installing a
  classic snap requires passing `--classic` to opt in explicitly to running without a sandbox, and
  publishing one requires manual review by the Snap Store.
* **devmode**: for snap developers only. It logs what strict confinement would block without actually
  blocking it, and cannot be released to the `stable` channel.

```show
title: "Following a snap channel"
text: "Step through installing a snap from the beta risk level when nothing is published there, then a refresh. The risk levels run from most stable on the left to least stable on the right; each line is a channel snapd can fetch from."
simplifies: "One track and four risk levels; branches, revisions kept for rollback and refresh windows are not shown. The revision numbers 41 and 42 are examples."
stage:
  nodes:
    stable: {at: [60, 40], icon: "🟢", label: latest/stable}
    candidate: {at: [260, 40], icon: "🟡", label: latest/candidate}
    beta: {at: [460, 40], icon: "🟠", label: latest/beta}
    edge: {at: [660, 40], icon: "🔴", label: latest/edge}
    snapd: {at: [360, 240], icon: "⚙", label: snapd on your host}
  links:
    - stable-snapd
    - candidate-snapd
    - beta-snapd
    - edge-snapd
tables:
  "the installed snap":
    columns: [field, value]
    rows:
      - [tracking, "…"]
      - [revision, "…"]
simulate:
  - caption: "You ask for the beta risk level. Nothing is published in beta right now."
    send: [{from: snapd, to: beta, label: "beta?", color: "#e03131", drop: "empty"}]
    tables: {"the installed snap": {set: [[tracking, latest/beta]]}}
  - caption: "snap falls back to the closest more stable level that has a release, here candidate. It mounts that revision read-only, because a snap is one read-only image."
    send: [{from: candidate, to: snapd, label: "rev 41", color: "#2b8a3e"}]
    tables: {"the installed snap": {set: [[revision, "41 (from candidate)"]]}}
  - caption: "Later the publisher releases revision 42 to beta. snapd checks for new revisions four times a day, and at its next automatic refresh it installs 42."
    send: [{from: beta, to: snapd, label: "rev 42", color: "#2b8a3e"}]
    tables: {"the installed snap": {set: [[revision, "42 (from beta)"]]}}
  - caption: "You were tracking latest/beta the whole time; you ran candidate's build only until beta had one. The refresh needed nothing from you, which is the point of snaps and also why administrators set refresh windows or hold updates."
```

## AppImage in brief

**AppImage** is the simplest of the three. Its core rule is straightforward: every AppImage is a single
regular file containing one app and its dependencies. You download the file, mark it executable, and run
it—AppImages "do not need to be installed" (AppImage documentation, "Running AppImages"). There is no app
store, no background service, and no package database. Adding the app to your desktop menu is optional and
handled by separate tools.

The project explains itself with a developer's complaint. You can say "I make binaries for Windows", but
for Linux you have to make them for Ubuntu, Debian, CentOS, openSUSE and so on, because each ships
different versions and combinations of libraries. It also speaks for users: someone who wants the latest
version on a stable distribution, or who is in a corporate or university environment and lacks permission to install applications
([AppImage documentation, Motivation](https://docs.appimage.org/introduction/motivation.html)). One file
that runs without an administrator answers both.

Inside, an AppImage pairs a tiny runtime program with a read-only filesystem image. When you launch it,
that runtime mounts the image using **Filesystem in Userspace (FUSE)**—a kernel feature that lets an
ordinary program provide a filesystem—and starts the app from inside.

Without FUSE support, the image
cannot mount and prints an error. The usual fix is installing version 2 of the FUSE library (`libfuse2`,
called `libfuse2t64` on Ubuntu 24.04).

As a last resort, running the AppImage with
`--appimage-extract-and-run` (an option built into the AppImage runtime) unpacks the image to a temporary
directory on disk instead of mounting it, runs the app from there, and deletes the temporary copy
afterwards (AppImage documentation, troubleshooting).

AppImage does not bundle everything. Core libraries that every Linux distribution is expected to ship, such
as the C library, are excluded using a list the project maintains. Developers are advised to build on the
oldest distribution they still support so the resulting file runs cleanly on newer ones (AppImage
documentation, "Concepts").

The project knows what this simplicity costs, and has decided to pay. Users regularly ask for shared
frameworks that several AppImages could use, which would save disk space. The answer is that AppImage
"will never implement such a feature", because it would break the rule of one app, one file
([AppImage documentation, Concepts](https://docs.appimage.org/introduction/concepts.html)). That is the
clearest contrast with Flatpak, whose runtimes are exactly such a shared framework.

The other cost falls
on you. With no database of installed AppImages, no package manager on the host can list them or update
them for you. That follows from the missing database and is the lesson's inference, not a statement of the AppImage project.

```show
title: "Running an AppImage"
text: "Step through starting one AppImage file, once with Filesystem in Userspace available and once without."
simplifies: "A type 2 AppImage; desktop integration and update tools are not shown."
stage:
  nodes:
    file: {at: [60, 130], icon: "📦", label: Editor.AppImage}
    mount: {at: [300, 40], icon: "📂", label: temporary mount}
    tmp: {at: [300, 230], icon: "🗜", label: extracted copy}
    app: {at: [540, 130], icon: "🖼", label: running app}
  links:
    - file-mount
    - file-tmp
    - mount-app
    - tmp-app
simulate:
  - caption: "You make the file executable and run it. Its runtime mounts the image inside it, read-only, at a temporary directory."
    send: [{from: file, to: mount, label: mount, color: "#1c7ed6"}]
  - caption: "The app starts from the mounted image. Nothing was installed on the host."
    send: [{from: mount, to: app, label: start, color: "#2b8a3e"}]
  - caption: "Filesystem in Userspace (FUSE) is the kernel feature that lets an ordinary program provide a mounted filesystem. On a host without it the mount fails, and the AppImage prints an error."
    send: [{from: file, to: mount, label: mount, color: "#e03131", drop: "no support"}]
  - caption: "With --appimage-extract-and-run it unpacks to disk, runs from there, and removes the copy afterwards: slower, but it works. Either way, nothing was installed on the host."
    send: [{path: [file, tmp, app], label: extract, color: "#e8590c"}]
```

## When to use which

The four ways to install software differ in who builds it, who updates it, and what it may touch.

| | Distribution packages | Flatpak | Snap | AppImage |
|---|---|---|---|---|
| Built by | the distribution's packagers | the app's developer, on a runtime | the app's developer | the app's developer |
| Libraries | shared, one copy per host | runtime shared, extras bundled | self-contained | bundled, except base libraries |
| Updates | apt or dnf, when you run them | `flatpak update` (checks remotes and downloads newer apps and runtimes when you run it) | snapd, automatically | a new file from the developer |
| Sandbox | — | yes, with portals | yes, unless classic | — |
| Fits | servers, system services, everything in the base system | desktop apps | desktop apps and tools | trying one app, no install |

**On a server, use distribution packages.** Flatpak's documentation notes it is "best suited for desktop
applications". It will not export background `systemd` services or `udev` hardware device rules from the
sandbox to the host, and kernel modules or drivers cannot be Flatpaks at all (Flatpak, "Introduction"). Yet services, libraries, and
the kernel are exactly what a server runs.

Distribution packages also keep security fixes in one place.
Debian Policy forbids packages from embedding their own copies of libraries the distribution already ships,
because duplicated code makes security vulnerabilities much harder to patch (Debian Policy, §4.13).

**On a desktop, Flatpak is often the better choice for apps.** You get the developer's latest release even
on a stable, slow-moving distribution. The sandbox limits what a misbehaving app can reach, while the
shared runtime receives updates from its maintainers.

**The trade-offs are real.** Updating bundled libraries falls on each app's developer. Flatpak's own
documentation warns that bundling adds a maintenance burden and recommends using the runtime's library
whenever one exists. The first app you install on a runtime also pulls down that entire runtime, though
OSTree stores any shared files just once. Finally, desktop integration is looser: a sandboxed app reaches
your files only through portals or explicit permissions, which is safer but can occasionally surprise you.

```show
title: "Picking a way to install"
text: "Step through three requests an administrator gets in one week."
simplifies: "Three simple cases; real choices also weigh support contracts, what the organization allows, and offline hosts."
stage:
  nodes:
    ask: {at: [60, 130], icon: "❓", label: request}
    distro: {at: [340, 30], icon: "📦", label: apt or dnf}
    flatpak: {at: [340, 130], icon: "🧱", label: Flatpak}
    appimage: {at: [340, 230], icon: "📄", label: AppImage}
  links:
    - ask-distro
    - ask-flatpak
    - ask-appimage
tables:
  "decisions":
    columns: [request, choice]
    rows:
      - ["web server on srv1", "…"]
      - ["newer image editor", "…"]
      - ["try one tool once", "…"]
simulate:
  - caption: "A web server for srv1: a system service with a systemd unit, which needs the host's security updates. Distribution packages."
    send: [{from: ask, to: distro, label: service, color: "#2b8a3e"}]
    tables: {"decisions": {set: [["web server on srv1", "apt or dnf"]]}}
  - caption: "A designer wants a newer image editor than the distribution ships, on a workstation. A sandboxed Flatpak from Flathub."
    send: [{from: ask, to: flatpak, label: desktop app, color: "#2b8a3e"}]
    tables: {"decisions": {set: [["newer image editor", "Flatpak"]]}}
  - caption: "A colleague wants to try a tool once, without installing anything. A single AppImage file, nothing installed."
    send: [{from: ask, to: appimage, label: one try, color: "#e8590c"}]
    tables: {"decisions": {set: [["try one tool once", "AppImage"]]}}
  - caption: "The question each time was who updates it and what it may touch. On a server, system software comes from distribution packages; Flatpak and AppImage are for desktop apps and one-off tries."
```

## Summary

- Flatpak, Snap and AppImage let a developer ship one build for many distributions, instead of waiting for each distribution to package the app.
- A Flatpak app comes from a remote, is named by a ref (kind, identifier, architecture, branch) and runs on a shared runtime. Anything else it needs is bundled inside the app.
- OSTree names each stored file by a checksum of its contents, so a file that several apps contain is kept on disk once.
- By default a Flatpak app reaches only its own files. Static permissions, portals and an administrator's overrides widen that.
- A portal hands over only what you pick, at the moment you pick it. A static permission covers everything of its kind, from the start.
- A snap is one read-only image that updates itself through a channel. Strict confinement isolates it; classic confinement doesn't.
- An AppImage is one file that runs without being installed. No database lists it, so updating it is up to you.
- On a server, system software comes from distribution packages, which share libraries and keep security fixes in one place.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Remote | A repository that Flatpak installs from, such as Flathub | Flatpak's pieces |
| Ref | The full name of one exact build: kind, identifier, architecture and branch | Flatpak's pieces |
| Runtime | The shared base of libraries that a Flatpak app runs on | Flatpak's pieces |
| Bundled library | A library shipped inside the app, because the runtime doesn't have it | Flatpak's pieces |
| OSTree | A system that versions and distributes binary files, much as Git does for source code | How Flatpak stores apps |
| Hard link | One of several directory entries that point to the same stored file | How Flatpak stores apps |
| Sandbox | An isolated environment that limits what an app can reach | The sandbox |
| Portal | A bridge through which a sandboxed app asks the host for one thing, such as a file | The sandbox |
| Override | An administrator's change to the permissions an app asked for | The sandbox |
| Channel | The release line a snap follows: track, risk and branch | Snap in brief |
| Confinement | Snap's sandbox, at the level strict, classic or devmode | Snap in brief |
| AppImage | A single file holding one app and its dependencies, run without installing it | AppImage in brief |

## Check your understanding

1. What are the four parts of a Flatpak ref, and what does each say?

   <details class="deeper"><summary>Answer</summary>

   The kind (`app` or `runtime`), the identifier in reverse domain-name style, the architecture, and the
   branch, the release line such as `stable`.

   </details>

2. Two Flatpak apps contain one identical file. How many copies are on disk, and why?

   <details class="deeper"><summary>Answer</summary>

   One. Flatpak stores files in a local OSTree repository and builds each app's files out of hard links into
   it, so identical files are stored once.

   </details>

3. What can a freshly installed Flatpak app reach without any permissions, and how can it still open your
   documents?

   <details class="deeper"><summary>Answer</summary>

   Its runtime, its own files and its own per-app directories, with no network and no access to your
   home directory. It opens documents through the file chooser portal, which hands in only the file you pick.

   </details>

4. What is the difference between strict and classic snap confinement?

   <details class="deeper"><summary>Answer</summary>

   A strict snap is isolated and reaches more only through interfaces; a classic snap has no isolation and
   accesses the system like a traditional package, and needs manual approval to be published.

   </details>

5. Why does a server's web service come from distribution packages, not Flatpak?

   <details class="deeper"><summary>Answer</summary>

   Flatpak is built for desktop apps: it doesn't export systemd services to the host. Distribution packages
   share libraries, so one security update fixes every service that uses them.

   </details>

## Where you'll see this

- `pkg-primer`: distribution packages, repositories and the shared libraries Flatpak contrasts with.
- `pkg-debian-apt`, `pkg-rpm-dnf`: installing a server's software the distribution way.
- `pkg-debian-repositories`, `pkg-rpm-repositories`: signed repositories, the distribution's answer to trust.
- `pkg-libraries`: the shared libraries that a runtime or a bundle replaces.

## Reference

- Flatpak project, ["Announcing Flatpak – Next Generation Linux Applications"](https://flatpak.org/press/flatpak-released/), press release, 21 June 2016: Flatpak previously named xdg-app, Alexander Larsson (lead developer, Red Hat) on developers' relationship with their users, Michael Meeks (The Document Foundation) on building LibreOffice on an ancient Linux version, runtimes, bundled libraries and sandboxing as the answer to fragmentation (Introduction)
- [Flatpak documentation, Introduction](https://docs.flatpak.org/en/latest/introduction.html): desktop applications, best suited for desktop apps, no systemd services or kernel modules (Flatpak's pieces, When to use which)
- [Flatpak documentation, Basic concepts](https://docs.flatpak.org/en/latest/basic-concepts.html): runtimes, bundled libraries, sandbox, portals, remotes, partial downloads (Flatpak's pieces, OSTree, The sandbox)
- [Flatpak documentation, Using Flatpak](https://docs.flatpak.org/en/latest/using-flatpak.html): remotes, `.flatpakrepo` files, identifiers, system-wide and `--user` installs (Flatpak's pieces)
- [Flatpak command reference](https://docs.flatpak.org/en/latest/flatpak-command-reference.html): the ref format, installation directories, `flatpak override`, `flatpak info --show-permissions` (Flatpak's pieces, The sandbox)
- [Flatpak documentation, Available runtimes](https://docs.flatpak.org/en/latest/available-runtimes.html): Freedesktop and the desktop runtimes, SDKs, release cadence (Flatpak's pieces)
- [Flatpak documentation, Under the hood](https://docs.flatpak.org/en/latest/under-the-hood.html): OSTree, hard links, files stored once, bubblewrap, namespaces and seccomp (OSTree, The sandbox)
- [Flatpak documentation, Sandbox permissions](https://docs.flatpak.org/en/latest/sandbox-permissions.html): default access, `--filesystem`, `--share`, `--socket`, `--device`, portals (The sandbox)
- [Flatpak documentation, Requirements & conventions](https://docs.flatpak.org/en/latest/conventions.html): `/app`, the runtime's file system, `~/.var/app` (The sandbox)
- [Flatpak documentation, Dependencies](https://docs.flatpak.org/en/latest/dependencies.html): bundling's maintenance burden, prefer the runtime's copy (When to use which)
- [Flathub, About](https://flathub.org/about) and [Flathub documentation, Installation](https://docs.flathub.org/docs/for-users/installation): Flathub as an app store, verified apps, remote subsets (Flatpak's pieces)
- [bubblewrap](https://github.com/containers/bubblewrap): unprivileged sandboxing tool used by Flatpak (The sandbox)
- [Flatseal](https://github.com/tchx84/Flatseal): a graphical tool for Flatpak permissions (The sandbox)
- [Snap documentation](https://snapcraft.io/docs): snaps, snapd, the Ubuntu family (Snap in brief)
- [Snap documentation, The snap format](https://snapcraft.io/docs/reference/development/yaml-schemas/the-snap-format/): SquashFS, mounted read-only under `/snap` (Snap in brief)
- [Snap documentation, Channels and tracks](https://snapcraft.io/docs/explanation/how-snaps-work/channels-and-tracks/): track, risk, branch, fallback to a more stable risk (Snap in brief)
- [Snap documentation, Manage updates](https://snapcraft.io/docs/how-to-guides/manage-snaps/manage-updates/): four refreshes a day, `refresh.timer`, `--hold` (Snap in brief)
- [Snap documentation, Snap confinement](https://snapcraft.io/docs/explanation/security/snap-confinement/) and [Ubuntu security documentation, Snap confinement](https://documentation.ubuntu.com/security/security-features/privilege-restriction/snap-confinement/): strict, classic, devmode, AppArmor, seccomp, interfaces, manual review (Snap in brief)
- [AppImage documentation, Concepts](https://docs.appimage.org/introduction/concepts.html): one app per file, what is bundled, building on old distributions (AppImage in brief)
- [AppImage documentation, Running AppImages](https://docs.appimage.org/user-guide/run-appimages.html): no installation, mounting, `--appimage-extract` (AppImage in brief)
- [AppImage documentation, FUSE troubleshooting](https://docs.appimage.org/user-guide/troubleshooting/fuse.html): Filesystem in Userspace, `libfuse2`, `--appimage-extract-and-run` (AppImage in brief)
- [Debian Policy, chapter 4: Source packages, §4.13](https://www.debian.org/doc/debian-policy/ch-source.html): embedded code copies and security (When to use which)
- Alexander Larsson, ["Flatpak – a history"](https://blogs.gnome.org/alexl/2018/06/20/flatpak-a-history/), blogs.gnome.org, 20 June 2018: Klik, Glick, the Brussels meeting, the 0.6.0 name change, why Flathub was started, what runtimes solve (Introduction, Flatpak's pieces)
- [OSTree documentation, Introduction](https://ostreedev.github.io/ostree/introduction/) and [Related projects](https://ostreedev.github.io/ostree/related-projects/): files stored by content, disk cost of an upgrade, read-only checkouts (OSTree)
- [bubblewrap README](https://raw.githubusercontent.com/containers/bubblewrap/main/README.md): why container tools don't suit ordinary users, and who defines the security policy (The sandbox)
- [Desktop Portal documentation](https://flatpak.github.io/xdg-desktop-portal/docs/): portals are usable by all apps, sandboxed ones included (The sandbox)
- Canonical, ["Universal 'snap' packages launch on multiple Linux distros"](https://ubuntu.com/blog/universal-snap-packages-launch-on-multiple-linux-distros), ubuntu.com, 14 June 2016: the aim of snaps, Mark Shuttleworth, automatic updates (Snap in brief)
- [Snap (software)](https://en.wikipedia.org/wiki/Snap_(software)), Wikipedia: first only on Ubuntu Core, other distributions from June 2016 (Snap in brief)
- [AppImage documentation, Motivation](https://docs.appimage.org/introduction/motivation.html): the reasons for users and for developers (AppImage in brief)
