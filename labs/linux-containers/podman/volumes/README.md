# Keeping data: volumes and bind mounts

## Before you start

- `containers-podman-run`: running and removing containers.
- `containers-primer`: the writable layer, and the user namespace of a rootless container.

## Scenario

Containers on `srv1` are now part of daily work, and the first complaint has arrived: "I wrote my notes in the container, removed it, and they're gone." Two more requests wait behind it.

- The web team wants a container that serves the status page in `/srv/www`, which they edit on the server. The container must not be able to change that page.
- The deployment user, `deploy`, has no root rights. They need to run a reporting container of their own that writes its report into `/home/deploy/out`.

In this lab you keep data outside a container's own layer: in a volume, or in a server directory, read-only where that is enough. And you learn what "root" means inside a container started by a normal user.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, Podman 5.4) | the server where you run containers | `eth1` `192.168.1.10/24` |
| `reg1` | Linux (Debian 13, docker-registry) | the lab's container registry, port 5000 | `eth1` `192.168.1.30/24` |

## Concepts for this lab

`containers-primer` explains layers and user namespaces in depth; this is the short version this lab needs.

### What's real here

The volumes, mounts, rootless containers and ID mapping in this lab are real Podman and real kernel features. What is unusual is where they run. `srv1` is itself a container, on the kernel of the virtual machine (VM) PYITE runs in, so your containers are containers inside a container (`containers-podman-run` explains how that works).

One difference shows in this lab's storage. Podman stacks image layers with an overlay file system: read-only layers below, one writable layer on top. `srv1`'s own files already sit on an overlay file system, and the kernel's overlay can't be stacked on it here (`podman info` reports the backing file system as `overlayfs`). So Podman on these nodes mounts its layers with `fuse-overlayfs`, a version of overlay that runs as a normal program instead of inside the kernel, through Filesystem in Userspace (FUSE). On a real server Podman uses the kernel's overlay directly; volumes and bind mounts, which this lab is about, work the same either way.

PYITE runs without internet access. The only image, Alpine Linux 3.20, comes from `reg1`, which loaded it at start from an archive stored in PYITE's lab image. That includes the copy `deploy` pulls in Part 3: no command here reaches the internet.

### A container's own layer goes with it

Each container gets one writable layer on top of its image, and every change lands there. Remove the container, and the layer is deleted with it. Where layers live is set by containers-storage.conf(5): `/var/lib/containers/storage` for root, `~/.local/share/containers/storage` for a normal user.

Data that must outlive the container goes somewhere else, mounted into it:

- A **named volume** is a directory Podman creates and manages, under its storage, by a name you choose (podman-volume(1)). `-v notes:/data` mounts the volume `notes` at `/data`; if it doesn't exist, `podman run` creates it.
- A **bind mount** mounts a directory of the server itself: `-v /srv/www:/www`. A source that starts with `/` is a path on the server; a plain name is a volume.

Either takes options after a second colon: `:ro` mounts it read-only (podman-run(1)).

### Rootless: root inside is you outside

A normal user can run Podman too. The trick is a **user namespace**: a kernel feature that gives a group of processes their own numbering of user IDs (user_namespaces(7)). Inside, a process can be user 0, root, while on the server it is an ordinary user. Picture a stage play: the actor is the king on stage, but has no power over anyone off stage.

The numbering, the **map**, comes from two places:

- The user's own ID becomes 0 inside.
- `/etc/subuid` (subuid(5)) gives each user a range of **subordinate IDs** for the rest. `deploy:100000:65536` lets `deploy` use 65536 IDs, starting at 100000.

Podman maps inside ID 1 to 100000, ID 2 to 100001, and so on:

| Inside the container | On `srv1` |
|---|---|
| 0 (root) | 1000 (`deploy`) |
| 1 | 100000 |
| N (from 1 to 65536) | 100000 + N − 1 |
| 1000 | 100999 |

Every file a container writes is owned, on disk, by the `srv1` ID from the right-hand column. And `deploy` on `srv1` is only ID 1000: to `deploy`, files owned by 100999 belong to someone else. `podman unshare COMMAND` runs a command inside `deploy`'s user namespace, where those IDs belong to `deploy`'s "root" (podman-unshare(1)).

## Part 1 — A named volume

### The idea

Write a file in a container's own layer and remove the container: the file is gone. Write it in a volume and it stays, and the next container that mounts the volume sees it.

| Command | What it does |
|---|---|
| `podman volume create NAME` | makes an empty named volume |
| `podman volume ls` | lists volumes |
| `podman volume inspect NAME` | shows its details; `Mountpoint` is the directory on the server |
| `podman volume rm NAME` | deletes it, with its data |

```show
title: "The layer goes, the volume stays"
text: "Step through a container that writes into the volume notes, its removal, and a second container that reads the note. The tables are podman ps -a, podman volume ls, and the volume's directory on srv1."
simplifies: "From a fresh run of this lab, with --name c1 and no --rm on the first container so it shows in the list; the image and the overlay mount are left out."
scene:
  type: table
  from: "containers-podman-volumes, a fresh run, Podman 5.4 on Debian 13"
tables:
  "podman ps -a":
    columns: [name, status]
    rows:
      - [ticker, Up 37 seconds]
  "podman volume ls":
    columns: [volume name, driver]
    rows: []
  "volumes/notes/_data":
    columns: [file, size]
    rows: []
simulate:
  - caption: "podman volume create notes makes an empty named volume. Only ticker, from lab 1, is in the container list."
    tables: {"podman volume ls": {set: [[notes, local]]}}
    mark: {"podman volume ls": {notes: ok}}
  - caption: "c1 mounts notes at /data and writes note.txt, then its command ends. The file lands in the volume's directory on srv1, 39 bytes, not in c1's own layer."
    tables:
      "podman ps -a": {set: [[c1, "Exited (0)"]]}
      "volumes/notes/_data": {set: [[note.txt, "39"]]}
    mark: {"volumes/notes/_data": {note.txt: ok}}
  - caption: "podman rm c1 removes the container and its writable layer. podman volume ls still lists notes: the volume isn't part of the container."
    tables: {"podman ps -a": {del: [c1]}}
    mark: {"podman volume ls": {notes: info}}
  - caption: "A second container mounts the same volume and prints first note: volumes outlive containers. The note outlived the container that wrote it, and stays until podman volume rm notes."
    mark: {"volumes/notes/_data": {note.txt: info}}
```

First see the problem:

```bash on:srv1
podman run --rm reg1:5000/library/alpine:3.20 sh -c 'echo hello > /tmp/x; cat /tmp/x'
podman run --rm reg1:5000/library/alpine:3.20 cat /tmp/x
```

```text
hello
cat: can't open '/tmp/x': No such file or directory
```

The first container wrote `/tmp/x` and read it back. The second couldn't find it: each `podman run` makes a new container with a fresh writable layer, and `--rm` deleted the first one's layer with the file in it.

**Predict.** After the first container exits, where on `srv1` will `note.txt` be?

**Task 1.** Create the volume `notes`, write your first note into it from one container, read it from another, and find it on the server. `-v notes:/data` mounts the volume `notes` at `/data` inside each container.

```bash on:srv1
podman volume create notes
podman run --rm -v notes:/data reg1:5000/library/alpine:3.20 sh -c 'echo "first note: volumes outlive containers" > /data/note.txt'
podman run --rm -v notes:/data reg1:5000/library/alpine:3.20 cat /data/note.txt
podman volume inspect notes --format '{{.Mountpoint}}'
ls -l /var/lib/containers/storage/volumes/notes/_data
```

### What happened

```text
notes
first note: volumes outlive containers
/var/lib/containers/storage/volumes/notes/_data
total 4
-rw-r--r-- 1 root root 39 Dec 16 06:49 note.txt
```

Line by line: `podman volume create` printed the new volume's name. The second container read the note the first one wrote. The mount point is the volume's directory on `srv1`, and `ls -l` shows the file there: owned by root (the containers ran as root), 39 bytes, which is the note's text and its line break.

So the note survived the container that wrote it. The volume is an ordinary directory under Podman's storage, which is why backups of a container server must include `/var/lib/containers/storage/volumes`. A volume stays until you remove it:

- `podman rm` and `podman container prune` leave volumes alone;
- `podman volume rm notes` deletes it with its data;
- `podman volume prune` deletes every volume no container uses.

```quiz
question: "You run podman run --rm -v logs:/var/log/app IMAGE and no volume called logs exists. What happens?"
choices:
  - text: "Podman creates the named volume logs and mounts it; it stays after the container is removed"
    correct: true
    why: "A source that isn't a path is a volume name, and podman run creates a missing named volume (podman-run(1))."
  - text: "It fails because the volume doesn't exist"
    why: "podman run creates it. Only a bind mount needs its source to exist."
  - text: "It mounts the directory logs from the current directory"
    why: "A bind mount source must start with /; logs is read as a volume name."
```

## Part 2 — A server directory, read-only

### The idea

A volume suits data that only the container uses. When people or other programs on the server work on the same files, a **bind mount** puts that server directory into the container. It is the same directory, seen at two paths, so changes show at once, both ways.

Add `:ro`, and the kernel refuses every write through that mount, whatever user the container runs as. That is how you let a container read a directory it must not change.

```show
title: "One directory, two ways in"
text: "Step through the web team editing /srv/www while the container web reads it."
simplifies: "The bind mount is drawn as a link; really it is the same directory seen at two paths."
stage:
  nodes:
    team: {at: [60, 140], icon: "⌨", label: "web team on srv1"}
    dir: {at: [280, 140], kind: server, label: "/srv/www"}
    web: {at: [500, 140], icon: "⚙", label: "web · /www (ro)"}
  links:
    - team-dir
    - dir-web
simulate:
  - caption: "web reads /www/index.html: it is /srv/www/index.html on srv1."
    send: [{from: dir, to: web, label: "index.html"}]
  - caption: "Something in web tries to overwrite the page. The mount is read-only, so the kernel refuses."
    send: [{from: web, to: dir, label: "write", drop: "read-only"}]
  - caption: "The web team edits the page on srv1. web sees the new text at once; no restart needed."
    send: [{from: team, to: dir, label: "edit"}, {from: dir, to: web, label: "new page", color: "#2b8a3e", at: 0.5}]
```

**Predict.** Inside `web` everything runs as root. Will `:ro` still stop it from writing?

**Task 2.** Run a container named `web` in the background with `/srv/www` mounted read-only at `/www`, and test it.

| Piece | Meaning |
|---|---|
| `-v /srv/www:/www:ro` | server directory `/srv/www`, at `/www` in the container, read-only |
| `sleep infinity` | a command that never ends, standing in for a web server, so the container keeps running |
| `podman exec web …` | read the page, then try to overwrite it, from inside `web` |
| `{{range .Mounts}}…{{end}}` | in the `--format` template: for each mount, print its type, source, destination and whether it is writable (`RW`) |

```bash on:srv1
podman run -d --name web -v /srv/www:/www:ro reg1:5000/library/alpine:3.20 sleep infinity
podman exec web cat /www/index.html
podman exec web sh -c 'echo defaced > /www/index.html'
podman inspect web --format '{{range .Mounts}}{{.Type}} {{.Source}} -> {{.Destination}} RW={{.RW}}{{end}}'
```

### What happened

```text
aa5f24e9894ce00e2866421f8bb15879e7f19f2f32532a4ae58f0209ecff633e
srv1 status page: all services up
sh: can't create /www/index.html: Read-only file system
bind /srv/www -> /www RW=false
```

Line by line: `-d` printed the container's ID. The page reads as the web team wrote it. The write failed, and the last line confirms one bind mount, `/srv/www` to `/www`, with `RW=false`.

Root inside got `Read-only file system`. The error comes from the mount, not from file permissions, so no user inside can get round it. Now change the page on `srv1`, the way the web team would, and read it from inside again:

```bash on:srv1
echo 'maintenance tonight 22:00' >> /srv/www/index.html
podman exec web cat /www/index.html
```

```text
srv1 status page: all services up
maintenance tonight 22:00
```

The new line shows inside `web` at once, with no restart: the container reads the server's own directory.

```quiz
question: "When is a bind mount the better choice, and when a named volume?"
choices:
  - text: "A bind mount when people or programs on the server use the same files; a named volume when only containers use the data"
    correct: true
    why: "A bind mount shares a directory you already manage; Podman creates and tracks a volume for you."
  - text: "A bind mount is always faster, so use it everywhere"
    why: "Both are directories on the same disk here. The difference is who manages the directory."
  - text: "A named volume is read-only, a bind mount is writable"
    why: "Both are writable unless you add :ro."
```

## Part 3 — A container without root

### The idea

`deploy` runs Podman without `sudo`: a **rootless** container. Its images, containers and volumes live in `deploy`'s own storage. So the first `podman run` as `deploy` pulls alpine again, from `reg1`, into `/home/deploy/.local/share/containers/storage`. Inside, the process thinks it's root; on `srv1` it is `deploy`, plus `deploy`'s subordinate IDs.

That matters with bind mounts. A program inside that runs as a user other than root, such as `--user 1000`, is ID 100999 on `srv1`. That ID has no right to write in a directory owned by `deploy`. There are two fixes:

- `podman unshare chown 1000:1000 DIR` gives the directory to user 1000 as seen from inside, which is 100999 on disk.
- The `:U` mount option does the same when the container starts: Podman changes the owner of the source to match the container's user (podman-run(1)).

```show
title: "Two users, two numbers"
text: "Step through who owns what when deploy's container writes into /home/deploy/out. The first table is deploy's uid_map; the second is ls -ln on srv1."
simplifies: "Group IDs map the same way and are left out; sizes and times are dropped from the listing."
scene:
  type: table
  from: "containers-podman-volumes, the README's run, Podman 5.4 on Debian 13"
tables:
  "uid_map (deploy)":
    columns: [inside, outside, count]
    rows:
      - ["0", "1000", "1"]
      - ["1", "100000", "65536"]
  "ls -ln on srv1":
    columns: [path, owner]
    rows:
      - [out/, "1000"]
simulate:
  - caption: "podman unshare cat /proc/self/uid_map: inside 0 is outside 1000, for one ID; inside 1 onward is outside 100000 onward, from deploy:100000:65536 in /etc/subuid."
    mark: {"uid_map (deploy)": {"0": info, "1": info}}
  - caption: "The first container runs as root inside: id -u prints 0. It creates by-root, and on srv1 the file belongs to 1000, deploy."
    tables: {"ls -ln on srv1": {set: [[out/by-root, "1000"]]}}
    mark: {"uid_map (deploy)": {"0": ok, "1": null}, "ls -ln on srv1": {out/by-root: ok}}
  - caption: "A container with --user 1000 is 100999 outside (100000 + 1000 − 1). The directory is 1000's: Permission denied."
    mark: {"uid_map (deploy)": {"0": null, "1": warn}, "ls -ln on srv1": {out/: bad}}
  - caption: "podman unshare chown 1000:1000 /home/deploy/out, as deploy: on disk the directory is now 100999's."
    tables: {"ls -ln on srv1": {set: [[out/, "100999"]]}}
    mark: {"ls -ln on srv1": {out/: {owner: ok}}}
  - caption: "Now the --user 1000 container may write. report.txt belongs to 100999 on srv1. Inside, podman unshare ls -ln shows the same files as 0 and 1000."
    tables: {"ls -ln on srv1": {set: [[out/report.txt, "100999"]]}}
    mark: {"ls -ln on srv1": {out/report.txt: ok}}
```

Read `deploy`'s mapping, then write as root inside and as user 1000 inside. You are root on `srv1`; `runuser -l deploy -c '…'` runs one command in a login shell as `deploy`, as if they had logged in. In order, the commands:

1. show `deploy`'s IDs, and their line in `/etc/subuid`;
2. print the map of `deploy`'s user namespace, from inside it;
3. run a container as `deploy` that prints its user ID inside and creates `/out/by-root`;
4. list the directory with numeric owners (`ls -ln`), as `srv1` sees it;
5. run a container as `deploy` with `--user 1000` that tries to write `/out/report.txt`.

```bash on:srv1
id deploy; grep deploy /etc/subuid
runuser -l deploy -c 'podman unshare cat /proc/self/uid_map'
runuser -l deploy -c 'podman run --rm -v /home/deploy/out:/out reg1:5000/library/alpine:3.20 sh -c "id -u; touch /out/by-root"'
ls -ln /home/deploy/out
runuser -l deploy -c 'podman run --rm --user 1000 -v /home/deploy/out:/out reg1:5000/library/alpine:3.20 sh -c "date > /out/report.txt"'
```

```text
uid=1000(deploy) gid=1000(deploy) groups=1000(deploy)
deploy:100000:65536
         0       1000          1
         1     100000      65536
0
total 0
-rw-r--r-- 1 1000 1000 0 Dec 16 06:49 by-root
sh: can't create /out/report.txt: Permission denied
```

Line by line: `deploy` is ID 1000, with 65536 subordinate IDs from 100000. Each `uid_map` line reads: start inside, start outside, how many. So inside 0 is outside 1000, for one ID, and inside 1 onward is outside 100000 onward, for 65536 IDs. The container printed `0`: it was root inside. Its file `by-root` belongs to 1000, `deploy`, on `srv1`. The `--user 1000` container was refused: it is 100999 on `srv1`, and the directory belongs to 1000. The first run as `deploy` also printed the pull of alpine into `deploy`'s storage (trimmed here).

**Predict.** After `podman unshare chown 1000:1000 /home/deploy/out`, what owner will `ls -ln` on `srv1` show for the directory?

**Task 3.** As `deploy`, give the directory to the container's user 1000 and write `report.txt` from a container running as that user. The last line lists the directory itself (`-d`) and its files, with numeric owners.

```bash on:srv1
runuser -l deploy -c 'podman unshare chown 1000:1000 /home/deploy/out'
runuser -l deploy -c 'podman run --rm --user 1000 -v /home/deploy/out:/out reg1:5000/library/alpine:3.20 sh -c "date > /out/report.txt"'
ls -ldn /home/deploy/out /home/deploy/out/*
```

### What happened

```text
drwxr-xr-x 2 100999 100999 4096 Dec 16 06:49 /home/deploy/out
-rw-r--r-- 1   1000   1000    0 Dec 16 06:49 /home/deploy/out/by-root
-rw-r--r-- 1 100999   1000   29 Dec 16 06:49 /home/deploy/out/report.txt
```

The columns are permissions, link count, owner ID, group ID, size, time and name. On disk the directory and the report belong to 100999. The report's group is 1000 because the container's group was 0, which maps to `deploy`'s own group. `by-root` is still 1000's, from the first run.

Seen from inside `deploy`'s namespace, the same files look familiar again. The block lists them there, then tries to remove `by-root` twice: once as plain `deploy`, once inside `podman unshare`.

```bash on:srv1
runuser -l deploy -c 'podman unshare ls -ln /home/deploy/out'
runuser -l deploy -c 'rm /home/deploy/out/by-root'
runuser -l deploy -c 'podman unshare rm /home/deploy/out/by-root'
```

```text
total 4
-rw-r--r-- 1    0 0  0 Dec 16 06:49 by-root
-rw-r--r-- 1 1000 0 29 Dec 16 06:49 report.txt
rm: cannot remove '/home/deploy/out/by-root': Permission denied
```

Plain `rm` as `deploy` failed: the directory now belongs to 100999, and on `srv1` `deploy` is only 1000. Inside `podman unshare` it worked silently. That is the everyday rule of rootless containers: manage the files a container's non-root user owns through `podman unshare`, or let `:U` set the owner when the container starts. Measured: `-v /home/deploy/out2:/out:U` with `--user 1000` left `out2` owned by 100999, the same result.

```quiz
question: "deploy's container runs as user 33 inside (www-data in many images). Which owner do its files get on srv1?"
choices:
  - text: "100032: inside ID N is 100000 + N − 1 for deploy"
    correct: true
    why: "uid_map maps 1 to 100000 for 65536 IDs, so 33 becomes 100032."
  - text: "33, the same number as inside"
    why: "Only a rootful container uses the server's own IDs."
  - text: "1000, because everything deploy runs is deploy's"
    why: "Only inside ID 0 maps to 1000. Other IDs map into the subordinate range."
```

## Verify

```console
labctl check containers-podman-volumes
```

The **Checks** panel runs the same checks.

## Security lens

- A rootful container's root is root on `srv1`. With `-v /:/host` it could change any file on the server. Mount only what the container needs, and `:ro` whenever it only reads.
- In a rootless container, root inside is `deploy` outside: escaping the namespaces gains an attacker `deploy`'s rights, not root's. Its other IDs, 100000 and up, belong to no account on `srv1` at all.
- Subordinate ranges must not overlap between users, or one user's container can own another user's files. `/etc/subuid` is worth reviewing like `/etc/sudoers`.
- Volumes hold data in clear under `/var/lib/containers/storage/volumes` (or the user's own storage). File permissions and backups apply to them like any other data.

## Further consideration

1. The web team now wants `web` to write an access log. Where would you put it, a volume or a bind mount, and which part of `/srv/www` should stay read-only?
2. `deploy` leaves the company. What happens to files their containers wrote, owned by 100999 and up, and what would you check before giving their subordinate range to a new user?

## Reference

- [podman-run(1)](https://docs.podman.io/en/latest/markdown/podman-run.1.html): `-v` with a volume name or a path, `:ro`, `:U`, `--user` (Concepts, Parts 1–3)
- [podman-volume(1)](https://docs.podman.io/en/latest/markdown/podman-volume.1.html): create, inspect, ls, rm, prune (Part 1)
- [containers-storage.conf(5)](https://github.com/containers/storage/blob/main/docs/containers-storage.conf.5.md): `graphroot` for root and for a normal user, the overlay driver (Concepts)
- [FUSE, the kernel documentation](https://docs.kernel.org/filesystems/fuse.html): Filesystem in Userspace, which `fuse-overlayfs` uses (Concepts)
- [podman-unshare(1)](https://docs.podman.io/en/latest/markdown/podman-unshare.1.html): running a command in the rootless user namespace (Part 3)
- [subuid(5)](https://man7.org/linux/man-pages/man5/subuid.5.html): subordinate user ID ranges (Concepts)
- [user_namespaces(7)](https://man7.org/linux/man-pages/man7/user_namespaces.7.html): `uid_map` and how IDs are mapped (Concepts, Part 3)
- [Podman rootless tutorial](https://github.com/containers/podman/blob/main/docs/tutorials/rootless_tutorial.md): `/etc/subuid`, storage in the home directory (Part 3)
