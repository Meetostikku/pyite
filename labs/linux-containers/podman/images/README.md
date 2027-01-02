# Building and sharing images

## Introduction

**What this lab is about.** `containers-primer` showed what an image is: a stack of layers plus a small configuration, each piece named by the digest of its content. `containers-podman-run` pulled one from the lab registry and ran it. This lab makes an image of your own from a recipe, pushes it to the registry, and publishes a second version next to the first.

**The problem it solves.** Copying the same file to every server by hand works until one copy is changed and the others aren't. An image in a registry turns that into one command per server, and every server that runs the same digest gets exactly the same files (the lesson's own reasoning, built on the digests `containers-primer` explains).

**Where the recipe came from.** The recipe is a **Containerfile**, a text file that automates the steps of creating an image. The Containerfile manual page names **Dockerfile** as an alternate name for the same file, with the same syntax. Podman and Buildah look for a Containerfile first and fall back to a Dockerfile; Docker looks only for a Dockerfile ([Containerfile(5)](https://github.com/containers/common/blob/main/docs/Containerfile.5.md)).

**Where this lab fits.** It is the second lab of the `containers-podman` series in the Containers and virtual machines module, after `containers-podman-run`. `containers-podman-volumes` comes next, then `containers-podman-services`.

## Before you start

- `containers-podman-run`: full image names, `podman run`, and why `srv1` only reaches `reg1`.
- `containers-primer`: layers, digests and how a pull works.
- The Hypertext Transfer Protocol (HTTP) in outline: a client sends a request such as GET, and the server answers with a status code such as 200 or 404.

## Scenario

Every server the team runs should greet people with the same message of the day: who to call, and when maintenance happens. Instead of copying a text file to every server, the team wants it as an image in the lab registry. Then any server can run it with one command, and everyone gets the same version. The text and a three-line recipe for the image are ready in `/root/motd` on `srv1`.

In this lab you build the image and see what it is made of. You push it to `reg1`. Then you publish a second version with a contact line, without breaking the first.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, Podman 5.4) | the server where you build and run images | `eth1` `192.168.1.10/24` |
| `reg1` | Linux (Debian 13, docker-registry) | the lab's container registry, port 5000 | `eth1` `192.168.1.30/24` |

## Concepts for this lab

`containers-primer` explains images, layers and digests in depth; this is the short version this lab needs.

### What's real here

The build, the image and the registry are all real; only the setting is unusual. `srv1` and `reg1` are themselves containers, on the kernel of the virtual machine (VM) PYITE runs in, so the build runs containers inside a container (`containers-podman-run` explains how that works). Because of that, Podman on these nodes stacks its layers with `fuse-overlayfs` instead of the kernel's own overlay driver; the layers and digests come out the same.

PYITE runs without internet access. The base image, Alpine Linux 3.25, was stored as an archive in PYITE's lab image when PYITE was built, and `reg1` loads it into its registry at start. Every pull and push in this lab goes to `reg1`; no command here reaches the internet. On a real server the base image would come from a public registry or a company mirror, and the registry you push to would want a login and an encrypted connection.

### A Containerfile is a recipe

A **Containerfile** lists the steps that make an image, one instruction per line (Containerfile(5); it is the same format as a Dockerfile, and Podman reads either name). The one in `/root/motd` uses three instructions:

- `FROM image`: start from this image. Everything else goes on top of it.
- `COPY source destination`: copy a file from the **build context**, the directory you give `podman build`, into the image.
- `CMD ["program", "argument"]`: what a container runs when `podman run` gives no command.

A **layer** is one set of file changes, stacked on the layers below it. Instructions that change files, such as `COPY` and `RUN` (which runs a command during the build), each add a layer. Instructions that only change settings, such as `CMD`, add a line to the image's history but no files: that line has size zero.

**Why a recipe file?** You could also start a container, change it by hand and save the result. That works once. Nobody can later tell what you did, or repeat it on a newer base (the lesson's own reasoning). The manual page compares a Containerfile to a Makefile, the classic recipe file for building programs: it automates the steps you would otherwise do by hand ([Containerfile(5)](https://github.com/containers/common/blob/main/docs/Containerfile.5.md)). It is also a small text file, so it can live in version control and be reviewed before anyone builds it.

<details class="deeper"><summary>Going deeper: why the order of the lines matters</summary>

Build tools keep the layers of earlier builds and use them again when nothing has changed. The rule is simple: when one step changes, that step and every step after it are done again ([Docker build cache](https://docs.docker.com/build/cache/)). The lesson's own reasoning for the rule: a later layer is a set of changes on top of the earlier ones, so it can't be reused once something beneath it is different.

That gives you a practical order (the lesson's own advice, not a quotation from the documentation). Put what rarely changes first, such as installing packages. Put what changes often last, such as your own files. The other way round, every small edit repeats the slow steps, and also creates new layers that every server has to download again.

The cache has a catch. A step that installs packages looks the same next month, so the old layer is used again, old package versions included. When you want fresh packages, you have to ask for a build without the cache.

</details>

### Every piece is named by its content

An image is made of three kinds of pieces (the Open Container Initiative (OCI) image specification):

| Piece | What it holds |
|---|---|
| layers | the files, one set of changes per layer |
| configuration | settings, such as the `CMD` to run, plus the list of layers |
| manifest | the image's parts list: which configuration and which layers make it up |

Each piece is named by its **digest**: a checksum of its content, made with the Secure Hash Algorithm SHA-256. It works like a fingerprint. Change one byte of a file, and the layer that holds it gets a new digest. Leave it alone, and it keeps the same digest in every image that uses it. That is how two images share a layer, on disk and in a registry.

A **tag** is different: it is a name that points at one manifest, and it can be moved. `motd:1` and `motd:2` are two tags. Nothing stops someone from pushing a new build as `motd:1` later. That is why you never change what a published version tag means.

**Why have both?** Because people and machines want different things. The distribution specification calls a tag a custom, human-readable pointer to a manifest, and one manifest may have many tags or none at all ([OCI distribution specification](https://github.com/opencontainers/distribution-spec/blob/main/spec.md)). A tag is easy to say, and it can follow the newest build. A digest is hard to say and can never follow anything. When you deploy by tag, you ask for "whatever is called this now"; by digest, for "exactly this".

The digest is also what makes a check possible. Each reference in a manifest carries the digest and the size of the piece it names. If you got the reference from someone you trust, the piece itself may come from a server you don't trust, because a changed piece has a different digest ([OCI descriptors](https://github.com/opencontainers/image-spec/blob/main/descriptor.md)).

### Talking to a registry

A registry is a web server with a fixed set of addresses: the Hypertext Transfer Protocol (HTTP) interface of the OCI distribution specification. Layers and configurations are stored as **blobs**, files named by their digest. A few requests are enough to look around:

| Request | Question it asks |
|---|---|
| `GET /v2/<name>/tags/list` | which tags does this repository have? |
| `GET /v2/<name>/manifests/<tag>` | give me the manifest for this tag |
| `HEAD /v2/<name>/blobs/<digest>` | do you have this blob? (200 yes, 404 no) |
| `GET /v2/_catalog` | which repositories do you have? (an extension of the Distribution registry on `reg1`; the specification leaves it out) |

You send them with `curl`, a command-line web client.

**Why plain web requests?** The present interface, version 2, replaced an older one that had problems in its design. The documentation of the new one lists what it was meant to improve: checking an image from a registry you don't fully trust, continuing a transfer that was cut off, and not sending a layer the registry already has ([Distribution documentation](https://distribution.github.io/distribution/spec/api/)).

You will see the last of these in Part 2. The lesson's own reasoning about why this suits plain web requests: every blob has its own fixed name and never changes, so ordinary web servers and caches could deliver it.

## Part 1 — Build an image

### The idea

Building an image means following the recipe. `podman build -t NAME DIRECTORY` reads `DIRECTORY/Containerfile` and runs its instructions in order, each in a temporary container. Then it saves ("commits") the result as an image called `NAME` (podman-build(1)).

| Part | Meaning |
|---|---|
| `-t NAME` | the image's name (its tag). The name also says where it will be pushed later, so you give it `reg1:5000/...` now |
| `DIRECTORY` | the build context: the Containerfile and the files `COPY` may use |

`podman history IMAGE` then lists the steps that made an image, newest first, with each layer's size (podman-history(1)).

```show
title: "Three instructions, one new layer"
text: "Step through podman build reading /root/motd/Containerfile. The first table is podman history's lines, oldest first (podman prints newest first); the second is the image's layer list."
simplifies: "The temporary build containers are left out; the CREATED and COMMENT columns are dropped and the digests are cut to their first digits."
scene:
  type: table
  from: "containers-podman-images, the README's run, Podman 5.4 on Debian 13"
tables:
  "podman history":
    columns: [step (created by), image ID, size]
    rows:
      - ["ADD alpine-minirootfs-3.25.1…", "<missing>", 9.11MB]
      - ["CMD [\"/bin/sh\"]", ab3fe4defd29, 0B]
  "layers":
    columns: [layer (digest), made by]
    rows:
      - ["88b4fb…", alpine]
simulate:
  - caption: "FROM reg1:5000/library/alpine:3.25: the new image starts as alpine, with alpine's history and its one layer, 88b4fb…, unchanged."
    mark: {"podman history": {"CMD [\"/bin/sh\"]": muted, "ADD alpine-minirootfs-3.25.1…": muted}, layers: {"88b4fb…": info}}
  - caption: "COPY motd.txt /etc/motd changes files, so it adds a layer: 2.56 kB, the /etc directory and the 62-byte file in a tar archive."
    tables:
      "podman history": {set: [["#(nop) COPY file:a3c6325c50ac2f…", "<missing>", 2.56kB]]}
      layers: {set: [["ca6673…", COPY motd.txt]]}
    mark: {"podman history": {"#(nop) COPY file:a3c6325c50ac2f…": {size: ok}}, layers: {"ca6673…": ok}}
  - caption: "CMD [\"cat\", \"/etc/motd\"] changes only the configuration: a line in the history with size 0B, and no new layer. motd:1 has two layers, alpine's shared one and one small new one."
    tables: {"podman history": {set: [["#(nop) CMD [\"cat\", \"/etc/motd\"]", a2fcc3fc9eba, 0B]]}}
    mark: {"podman history": {"#(nop) CMD [\"cat\", \"/etc/motd\"]": {size: info}}}
```

First look at the recipe, and at the images `srv1` already has:

```bash on:srv1
cat /root/motd/Containerfile
podman images
```

```text
# The message-of-the-day image: alpine plus one text file.
FROM reg1:5000/library/alpine:3.25
COPY motd.txt /etc/motd
CMD ["cat", "/etc/motd"]
REPOSITORY                TAG         IMAGE ID      CREATED       SIZE
reg1:5000/library/alpine  3.25        ab3fe4defd29  8 months ago  9.11 MB
```

The recipe is the three instructions from Concepts. The only image so far is alpine, the base the recipe starts `FROM`.

**Predict.** How many layers will the new image have, and how big will the new one be compared to alpine's?

**Task 1.** Build the image `reg1:5000/lab/motd:1` from `/root/motd`, run it, and look at its history. `podman run --rm` with no command runs the image's `CMD`, so it should print the message.

```bash on:srv1
podman build -t reg1:5000/lab/motd:1 /root/motd
podman run --rm reg1:5000/lab/motd:1
podman history reg1:5000/lab/motd:1
```

### What happened

```text
STEP 1/3: FROM reg1:5000/library/alpine:3.25
STEP 2/3: COPY motd.txt /etc/motd
--> a2fcc3fc9eba
STEP 3/3: CMD ["cat", "/etc/motd"]
COMMIT reg1:5000/lab/motd:1
--> c7b2312b5d9e
Successfully tagged reg1:5000/lab/motd:1
c7b2312b5d9e0f458f3b7c8bd9af278ecb6faabaae079da66f0c644ad055a0fe
Welcome to srv1. Maintenance window: Sundays 02:00-04:00 UTC.
ID            CREATED                 CREATED BY                                     SIZE        COMMENT
a2fcc3fc9eba  Less than a second ago  /bin/sh -c #(nop) CMD ["cat", "/etc/motd"]     0B          
<missing>     Less than a second ago  /bin/sh -c #(nop) COPY file:a3c6325c50ac2f...  2.56kB      FROM reg1:5000/library/alpine:3.25
ab3fe4defd29  8 months ago            CMD ["/bin/sh"]                                0B          buildkit.dockerfile.v0
<missing>     8 months ago            ADD alpine-minirootfs-3.25.1-aarch64.tar....  9.11MB      buildkit.dockerfile.v0
```

Read the output in three pieces:

- **The build.** Podman worked through the three `STEP`s, committed the result, and printed the new image's ID, `c7b2312b5d9e…`. The image ID is the start of the configuration's digest. Yours will differ, because the configuration includes the build time.
- **The run.** The container ran `CMD`, `cat /etc/motd`, and printed the message.
- **The history.** The columns are an ID, when the step ran, the instruction that made it, the size it added, and a comment. The bottom two lines are alpine's own history, inherited unchanged; the top two are yours.
  - Only the `COPY` line added anything: 2.56 kB. That is the layer's size as a tar archive, which stores the `/etc` directory and the file in 512-byte blocks; the text itself is 62 bytes.
  - The `CMD` line added 0 bytes.
  - `<missing>` means that step has no image ID of its own, which is normal for steps inside an image you pulled or built in one go.

<details class="deeper"><summary>Going deeper: the same recipe, a different image ID</summary>

Build the same Containerfile on two machines and you normally get two image IDs, even though both containers print the same text. The configuration records when the image was built, and a layer's archive records the time of each file. Different times are different bytes, and different bytes have a different digest. podman-build(1) says the same about its fixed-time option: the image's hash can stay the same across identical builds.

That matters when you want proof. A build is **reproducible** if anyone who has the same source, tools and instructions gets a result that is identical bit by bit ([Reproducible Builds](https://reproducible-builds.org/docs/definition/)). Then a second person can build the image and compare digests, instead of trusting the machine that built the first one.

Times are one of the main obstacles, so there is a common convention for them: a variable called SOURCE_DATE_EPOCH, which tells build tools to use a fixed date instead of the present one ([SOURCE_DATE_EPOCH](https://reproducible-builds.org/docs/source-date-epoch/)). Podman's build command has options for the same purpose, such as a fixed creation time (podman-build(1)). A fixed date alone isn't enough, though. A step that downloads "the newest version" still gives a different result next month.

</details>

The image's layer list shows the sharing directly. `--format '{{.RootFS.Layers}}'` prints just the list of layer digests:

```bash on:srv1
podman image inspect reg1:5000/library/alpine:3.25 --format '{{.RootFS.Layers}}'
podman image inspect reg1:5000/lab/motd:1 --format '{{.RootFS.Layers}}'
```

```text
[sha256:88b4fba61c4c714a2fc173ddf7e9324a257304696830bf41ad28ecc58c11c95f]
[sha256:88b4fba61c4c714a2fc173ddf7e9324a257304696830bf41ad28ecc58c11c95f sha256:ca66735555e5ad09bdf0bb3c1b9f2395a5b35a98e125e04f2e7750e38d24aca5]
```

Alpine has one layer, `88b4fb…`. `motd:1` has that same layer first, then its own, `ca6673…`. `podman images` shows both images at 9.11 megabytes because each image counts all its layers, but the alpine layer is stored once.

```quiz
question: "You add the line RUN apk add curl to a Containerfile, between FROM and COPY. What does the new image get?"
choices:
  - text: "One more layer with the files apk added, between alpine's layer and the COPY layer"
    correct: true
    why: "Each instruction that changes files adds a layer, in the order of the Containerfile (Containerfile(5))."
  - text: "Nothing: RUN only runs at podman run time"
    why: "That is CMD. RUN runs during the build and its changes are kept."
  - text: "A changed alpine layer with curl in it"
    why: "Layers below never change; new files go in a new layer on top."
```

## Part 2 — Push it to the registry

### The idea

Pushing shares the image: once it is in the registry, any server can pull it. `podman push NAME` sends an image to the registry its name points at (podman-push(1)). The registry stores the blobs first (the layers and the configuration), then the manifest that ties them together under the tag.

The order is the normal one: the distribution specification describes the blobs being uploaded first and the manifest last, and says a registry may reject a manifest that points at a blob it doesn't have ([OCI distribution specification](https://github.com/opencontainers/distribution-spec/blob/main/spec.md)). The lesson's own reasoning for why it helps: with the pieces there first, nobody can pull a half-finished image, because until the manifest arrives the tag doesn't exist, or still points at the old build.

Podman avoids sending what the registry already has. Before uploading a blob, it asks whether the registry has it. If the same blob sits in another repository on that registry, Podman asks to **mount** it from there instead. The registry then links it into the new repository, and not a single byte of it is sent (OCI distribution specification, "Mounting a blob from another repository").

Mounting is only an offer. The specification lets the registry say no by answering as if a normal upload had begun, and the client then sends the blob ([OCI distribution specification](https://github.com/opencontainers/distribution-spec/blob/main/spec.md)). So a push works either way; it is just slower without the shortcut.

```show
title: "Pushing motd:1 to reg1"
text: "Step through the requests reg1's log recorded during the push."
simplifies: "Each upload is drawn as one arrow; really it is a POST, a PATCH with the data and a PUT. Digests are shortened."
stage:
  nodes:
    srv1: {at: [60, 140], kind: host, label: "srv1 · podman push"}
    reg1: {at: [480, 140], kind: server, label: "reg1:5000"}
  links:
    - srv1-reg1
tables:
  "reg1: lab/motd":
    columns: [piece, how it got there]
    rows: []
simulate:
  - caption: "Podman asks for each blob with a `HEAD` request. lab/motd is a new repository, so the answers are 404."
    send: [{from: srv1, to: reg1, label: "HEAD ca6673…?"}, {from: reg1, to: srv1, label: "404", color: "#c92a2a", at: 0.5}]
  - caption: "Alpine's layer already lives in library/alpine. Podman asks reg1 to mount it from there: nothing is uploaded. (b9d22f… is that layer's compressed digest; the output below explains why it differs from 88b4fb….)"
    send: [{from: srv1, to: reg1, label: "POST ?mount=b9d22f…&from=library/alpine"}, {from: reg1, to: srv1, label: "201", color: "#2b8a3e", at: 0.5}]
    tables: {"reg1: lab/motd": {set: [["layer b9d22f…", "mounted"]]}}
  - caption: "The two pieces reg1 doesn't have anywhere, the small new layer and the configuration, are uploaded."
    send: [{from: srv1, to: reg1, label: "upload new layer"}, {from: srv1, to: reg1, label: "upload config", at: 0.4}]
    tables: {"reg1: lab/motd": {set: [["layer 4cc680…", uploaded], ["config c7b231…", uploaded]]}}
  - caption: "Last, the manifest under the tag 1. Now lab/motd:1 can be pulled. Outcome: only the small layer and the configuration crossed the network; alpine's layer was linked, not sent."
    send: [{from: srv1, to: reg1, label: "PUT manifests/1"}, {from: reg1, to: srv1, label: "201", color: "#2b8a3e", at: 0.5}]
    tables: {"reg1: lab/motd": {set: [["tag 1", "manifest"]]}}
```

```show
title: "Pushing motd:1, request by request"
text: "Step through the requests reg1's log recorded for the push of motd:1, with the status code reg1 sent back for each."
simplifies: "The requests and digests are those of the log shown under Task 2; the status codes were read in a second run of this lab, which asked about the two layers in the other order. Digests are cut to 6 digits, and each PATCH that carries data shares an arrow with its PUT."
scene:
  type: ladder
  from: "containers-podman-images, the README's run and a fresh run: reg1's access log, Podman 5.4.2"
  parties: [{srv1: srv1 · podman push}, {reg1: reg1:5000}]
simulate:
  - caption: "Podman asks about each of motd:1's two layers with a HEAD request. lab/motd is a new repository, so reg1 answers 404 to both."
    send:
      - {from: srv1, to: reg1, label: "HEAD blobs/88b4fb… (alpine)"}
      - {from: reg1, to: srv1, label: "404", color: "#c92a2a", at: 0.3}
      - {from: srv1, to: reg1, label: "HEAD blobs/ca6673… (new layer)", at: 0.6}
      - {from: reg1, to: srv1, label: "404", color: "#c92a2a", at: 0.9}
  - caption: "Alpine's layer already lives in library/alpine. Podman asks reg1 to mount it from there, by its compressed digest b9d22f…: 201, and not a byte of it is sent."
    send:
      - {from: srv1, to: reg1, label: "POST ?mount=b9d22f…&from=library/alpine"}
      - {from: reg1, to: srv1, label: "201 (mounted)", color: "#2b8a3e", at: 0.5}
    mark: {reg1: alpine layer linked}
  - caption: "The new layer has nowhere to come from, so it is uploaded: a POST opens an upload (202), and PATCH with the data and PUT with its compressed digest, 4cc680…, finish it (201)."
    send:
      - {from: srv1, to: reg1, label: POST uploads/}
      - {from: reg1, to: srv1, label: "202", at: 0.3}
      - {from: srv1, to: reg1, label: "PATCH + PUT ?digest=4cc680…", at: 0.6}
      - {from: reg1, to: srv1, label: "201", color: "#2b8a3e", at: 0.9}
  - caption: "The same for the configuration, c7b231…: HEAD says 404, and it is uploaded."
    send:
      - {from: srv1, to: reg1, label: "HEAD blobs/c7b231… (config)"}
      - {from: reg1, to: srv1, label: "404", color: "#c92a2a", at: 0.3}
      - {from: srv1, to: reg1, label: "POST, PATCH, PUT ?digest=c7b231…", at: 0.6}
      - {from: reg1, to: srv1, label: "201", color: "#2b8a3e", at: 0.9}
  - caption: "Last, the manifest under the tag 1. Only the small layer and the configuration crossed the network."
    send:
      - {from: srv1, to: reg1, label: PUT manifests/1}
      - {from: reg1, to: srv1, label: "201", color: "#2b8a3e", at: 0.5}
    mark: {reg1: "lab/motd:1 stored"}
```

Ask the registry which repositories it has before you push. The trailing `echo` only adds a line break after the registry's answer.

```bash on:srv1
curl -s http://reg1:5000/v2/_catalog; echo
```

```text
{"repositories":["library/alpine"]}
```

So far the registry holds only `library/alpine`, the base image `reg1` loaded at start.

**Predict.** Alpine's layer is 4.2 megabytes compressed. Will `podman push` send it to `reg1` again?

**Task 2.** Push `reg1:5000/lab/motd:1` and ask the registry for the repository's tags:

```bash on:srv1
podman push reg1:5000/lab/motd:1
curl -s http://reg1:5000/v2/lab/motd/tags/list; echo
```

### What happened

```text
Getting image source signatures
Copying blob sha256:ca66735555e5ad09bdf0bb3c1b9f2395a5b35a98e125e04f2e7750e38d24aca5
Copying blob sha256:88b4fba61c4c714a2fc173ddf7e9324a257304696830bf41ad28ecc58c11c95f
Copying config sha256:c7b2312b5d9e0f458f3b7c8bd9af278ecb6faabaae079da66f0c644ad055a0fe
Writing manifest to image destination
{"name":"lab/motd","tags":["1"]}
```

Podman printed "Copying blob" for both layers, then the configuration, then wrote the manifest. The registry now lists the tag `1` under `lab/motd`. But "Copying blob" appears for every layer, even one Podman never sends. `reg1`'s own log tells the truth.

The command below reads it on `reg1`. Each piece of the pipeline trims the log a little:

| Piece | What it does |
|---|---|
| `journalctl -u docker-registry -o cat --no-pager` | the registry service's log, messages only, without a pager |
| `grep -oE '"(HEAD\|POST\|PUT) /v2/lab/motd/[^ ]*'` | keep only the `HEAD`, `POST` and `PUT` requests for `lab/motd`; the `PATCH` requests that carry the data are left out |
| `sed -E 's/_state=[^&]*&?//; s/[?&]$//'` | remove the long upload-state strings |
| `cut -c1-100` | keep the first 100 characters of each line |
| `head -9` | keep the first 9 requests: the push of `motd:1` |

```bash on:reg1
journalctl -u docker-registry -o cat --no-pager | grep -oE '"(HEAD|POST|PUT) /v2/lab/motd/[^ ]*' | sed -E 's/_state=[^&]*&?//; s/[?&]$//' | cut -c1-100 | head -9
```

```text
"HEAD /v2/lab/motd/blobs/sha256:88b4fba61c4c714a2fc173ddf7e9324a257304696830bf41ad28ecc58c11c95f
"HEAD /v2/lab/motd/blobs/sha256:ca66735555e5ad09bdf0bb3c1b9f2395a5b35a98e125e04f2e7750e38d24aca5
"POST /v2/lab/motd/blobs/uploads/?from=library%2Falpine&mount=sha256%3Ab9d22f021e433758234d99c4053bf
"POST /v2/lab/motd/blobs/uploads/
"PUT /v2/lab/motd/blobs/uploads/99156b07-7598-47a1-ab9e-2e07ff6715ea?digest=sha256%3A4cc6804fee596b5
"HEAD /v2/lab/motd/blobs/sha256:c7b2312b5d9e0f458f3b7c8bd9af278ecb6faabaae079da66f0c644ad055a0fe
"POST /v2/lab/motd/blobs/uploads/
"PUT /v2/lab/motd/blobs/uploads/5c8e88ec-fd2f-4b60-9777-ca12417b73c3?digest=sha256%3Ac7b2312b5d9e0f4
"PUT /v2/lab/motd/manifests/1
```

Read it top to bottom:

- **Asking.** The first two `HEAD` requests ask about the two layers; `lab/motd` is new, so both got 404.
- **Mounting.** The `POST` with `mount=` and `from=library%2Falpine` (`%2F` is a `/`) is the mount: alpine's layer was linked, not sent.
- **Uploading.** Then come two uploads, each a `POST` to start and a `PUT` to finish: your layer (`4cc680…`, its compressed digest), and, after one more `HEAD` to check, the configuration (`c7b231…`).
- **Tagging.** The last `PUT` stores the manifest under the tag `1`.

The upload IDs are random; yours will differ.

Why `b9d22f…` and not `88b4fb…`? On disk Podman names a layer by its unpacked content. In a registry the layer travels compressed with gzip, and the compressed file has a digest of its own. Podman remembered from its pull which compressed blob in `library/alpine` matches that layer, and asked `reg1` to mount it. So only two small uploads were real: your layer and the configuration.

```quiz
question: "A colleague runs podman pull reg1:5000/lab/motd:1 on another server that already has alpine 3.25 from reg1. What travels?"
choices:
  - text: "The manifest, the configuration and the one small layer; alpine's layer is already there, with the same digest"
    correct: true
    why: "A client fetches only the blobs it doesn't have, by digest (OCI distribution specification)."
  - text: "Everything, because it is a different repository"
    why: "Local storage goes by digest, not by repository name."
  - text: "Only the manifest; the layers are fetched when a container starts"
    why: "podman pull fetches every missing layer before it reports success."
```

## Part 3 — A second version

### The idea

A change to a file means a new build, and a new build gets a **new tag**: `motd:2`, not a new `motd:1`. Servers that run `motd:1` keep getting exactly what they had. Servers that want the change ask for `2`.

The digests make this cheap. `FROM` and the alpine layer haven't changed, so version 2 shares that layer with version 1 and with alpine. Only the changed layer is new.

```show
title: "Pushing motd:2: only what changed"
text: "Step through the second push: what podman prints, then what reg1's log says happened."
simplifies: "From a fresh run of this lab, so the digests differ from the output above. The log lines are cut to the request and the status code, digests to 8 digits, and the PATCH lines and the first push's lines are left out."
scene:
  type: terminal
  host: "root@srv1, then root@reg1"
  prompt: "#"
  from: "containers-podman-images, a fresh run, Podman 5.4.2 and reg1's access log"
simulate:
  - caption: "podman push prints Copying blob for both layers, alpine's included, whether it sends them or not."
    run:
      cmd: podman push reg1:5000/lab/motd:2
      out: |
        Getting image source signatures
        Copying blob sha256:19fee6749f0c3a6764a6159911550d5578fba6a277411a49377f77032e39d5b5
        Copying blob sha256:88b4fba61c4c714a2fc173ddf7e9324a257304696830bf41ad28ecc58c11c95f
        Copying config sha256:35b3374cce96ebecece2c31d474c25c55bcd9a5fa1769d77d0ddc728db947929
        Writing manifest to image destination
      hl: {"Copying blob sha256:88b4fba61c4c714a2fc173ddf7e9324a257304696830bf41ad28ecc58c11c95f": warn}
  - caption: "On reg1, the log of the same push. Alpine's compressed layer, b9d22f…, gets 200: lab/motd has it since the first push, so it is not sent."
    run:
      cmd: journalctl -u docker-registry -o cat --no-pager | grep '/v2/lab/motd/'
      out: |
        "HEAD /v2/lab/motd/blobs/sha256:19fee674… HTTP/1.1" 404
        "HEAD /v2/lab/motd/blobs/sha256:88b4fba6… HTTP/1.1" 404
        "HEAD /v2/lab/motd/blobs/sha256:b9d22f02… HTTP/1.1" 200
      hl: {"b9d22f02… HTTP/1.1\" 200": ok}
  - caption: "Only the new layer and the new configuration are uploaded, and the manifest goes under the tag 2. Tag 1 keeps its own manifest."
    run:
      out: |
        "POST /v2/lab/motd/blobs/uploads/ HTTP/1.1" 202
        "PUT /v2/lab/motd/blobs/uploads/4cea883c-…?digest=sha256%3Aef92964c… HTTP/1.1" 201
        "HEAD /v2/lab/motd/blobs/sha256:35b3374c… HTTP/1.1" 404
        "POST /v2/lab/motd/blobs/uploads/ HTTP/1.1" 202
        "PUT /v2/lab/motd/blobs/uploads/ea96cc42-…?digest=sha256%3A35b3374c… HTTP/1.1" 201
        "PUT /v2/lab/motd/manifests/2 HTTP/1.1" 201
      hl: {"manifests/2 HTTP/1.1\" 201": ok, "ef92964c": info}
```

**Predict.** After you add a line to `motd.txt` and rebuild, which of the image's layers get a new digest?

**Task 3.** Add the contact line, build and push version 2, and check that both tags are in the registry. `echo '…' >> FILE` adds the line at the end of `motd.txt` (`>>` appends; a single `>` would replace the file). Run the block once: each run adds the line again.

```bash on:srv1
echo 'Contact: ops@example.net' >> /root/motd/motd.txt
podman build -t reg1:5000/lab/motd:2 /root/motd
podman push reg1:5000/lab/motd:2
curl -s http://reg1:5000/v2/lab/motd/tags/list; echo
podman run --rm reg1:5000/lab/motd:2
```

### What happened

```text
{"name":"lab/motd","tags":["1","2"]}
Welcome to srv1. Maintenance window: Sundays 02:00-04:00 UTC.
Contact: ops@example.net
```

(The build and push lines are trimmed.) The registry lists both tags, and version 2 prints the new contact line.

Now compare the layers, as Podman sees them and as the registry stores them. The `curl` asks for tag 2's manifest. The `Accept` header asks for the OCI manifest format, the one this push wrote:

```bash on:srv1
podman image inspect reg1:5000/lab/motd:2 --format '{{.RootFS.Layers}}'
curl -s -H 'Accept: application/vnd.oci.image.manifest.v1+json' http://reg1:5000/v2/lab/motd/manifests/2; echo
```

```text
[sha256:88b4fba61c4c714a2fc173ddf7e9324a257304696830bf41ad28ecc58c11c95f sha256:7aac4a8c9a01609b2f8b601d0fea04c345c87f9fbec03ecbae4cd2ed89d31b09]
{"schemaVersion":2,"mediaType":"application/vnd.oci.image.manifest.v1+json","config":{"mediaType":"application/vnd.oci.image.config.v1+json","digest":"sha256:9d941cb91cc3bd4419877a496fcac43304a443b8b44e375b1fbdc4450525119c","size":1091},"layers":[{"mediaType":"application/vnd.oci.image.layer.v1.tar+gzip","digest":"sha256:b9d22f021e433758234d99c4053bf0d04d4b8fed9ec35118338088a3bb12f330","size":4214323},{"mediaType":"application/vnd.oci.image.layer.v1.tar+gzip","digest":"sha256:be1c0cd6d52d1d50eb7a4346b679bdc0943e7f525ba3d178ac843fef4c88145f","size":219}],"annotations":{"org.opencontainers.image.base.digest":"sha256:1791459059141328ad9561cfd9318bce1c77c76352b784e76b56b81ef08f7dce","org.opencontainers.image.base.name":"reg1:5000/library/alpine:3.25"}}
```

The first line is Podman's view: alpine's layer `88b4fb…`, then a new one, `7aac4a…`, unlike `motd:1`'s `ca6673…`. The manifest is the registry's view. Read its fields:

- `config`: the configuration blob, its digest and its size, 1091 bytes.
- `layers`: two blobs, each compressed (`tar+gzip`). The first is alpine's `b9d22f…`, 4214323 bytes (4.2 megabytes), the same as in `motd:1`. The second, `be1c0c…`, is the only new one: 219 bytes.
- `annotations`: notes added at build time. They record which base image the build started from.

The manifest is in the OCI format, which podman-build(1) gives as the default format of a build. The alpine image it was built on came in Docker's format. podman-push(1) names no default format for `podman push`; `--format` chooses the manifest type to use when pushing. If you push twice, the second push only sends `HEAD` for each blob and gets 200 every time.

```quiz
question: "Someone rebuilds the first motd.txt and pushes it again as motd:1, a week later. What happens to servers that pull motd:1?"
choices:
  - text: "They get the new build: a tag is just a pointer, and it now points at the new manifest"
    correct: true
    why: "PUT manifests/1 replaces what the tag points at. Pull by digest (motd@sha256:…) to always get the same build."
  - text: "The registry refuses, because tag 1 exists"
    why: "reg1 accepted it: pushing another image under an existing tag there changed the Docker-Content-Digest the tag answers with."
  - text: "Both builds are kept under tag 1 and the newer one wins at random"
    why: "A tag points at one manifest at a time."
```

## Summary

- A Containerfile is a repeatable recipe. You built an image from three instructions, and only the one that changed files added a layer.
- Layers, configuration and manifest are each named by a digest of their content, so two images can share a layer.
- A tag is a movable pointer to a manifest; a digest never moves. Give each new build a new tag.
- A push stores the layers and the configuration first and the manifest last, so nobody can pull a half-finished image.
- The registry's log showed that alpine's layer was mounted from another repository, not sent. Only the small layer and the configuration were uploaded.
- The same layer has two digests: one for its unpacked content on disk, and one for the compressed file in the registry.
- Version 2 shares alpine's layer with version 1. Only the changed layer and a new configuration were new, and version 1 stayed as it was.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Containerfile | A text file with the steps that make an image, one instruction per line | A Containerfile is a recipe |
| Build context | The directory you give the build, from which files can be copied into the image | A Containerfile is a recipe |
| Layer | One set of file changes, stacked on the layers below it | A Containerfile is a recipe |
| Configuration | An image's settings, such as the command to run, plus its list of layers | Every piece is named by its content |
| Manifest | The image's parts list: which configuration and which layers make it up | Every piece is named by its content |
| Digest | A checksum of a piece's content, used as its name | Every piece is named by its content |
| Tag | A name that points at one manifest and can be moved | Every piece is named by its content |
| Blob | A layer or configuration stored in a registry under its digest | Talking to a registry |
| Mount (a blob) | Linking a blob from another repository on the same registry instead of sending it | Part 2 |
| Reproducible build | A build that gives a bit-by-bit identical result from the same source, tools and instructions | Part 1 |

## Verify

```console
labctl check containers-podman-images
```

The **Checks** panel runs the same checks.

## Security lens

- Anyone on the lab network can push to `reg1`: the lab removed its login. A real registry needs authentication for pushes at least, or anybody can overwrite `lab/motd:1` with an image of their own.
- A `FROM` with a tag trusts whoever controls that tag. Pinning a digest (`FROM reg1:5000/library/alpine@sha256:…`) builds on exactly what you checked, at the cost of updating it by hand when the base gets security fixes.
- Everything `COPY` brings in ends up in a layer that anyone who can pull the image can read, even if a later step deletes it: the earlier layer still holds it. Never copy secrets into an image.

## Further consideration

1. Your servers run `motd:2`. A colleague says "just always use `latest`". What would you gain and lose, for rollouts and for rolling back?
2. The alpine base layer gets a security fix. What do you have to do so that `motd` gets it too, and how would you know which of your images are built on the old one?

## Reference

- [Containerfile(5)](https://github.com/containers/common/blob/main/docs/Containerfile.5.md): `FROM`, `COPY`, `RUN`, `CMD`, the build context, Dockerfile as an alternate name and which name each tool looks for (Introduction, Concepts, Part 1)
- [podman-build(1)](https://docs.podman.io/en/latest/markdown/podman-build.1.html), [podman-history(1)](https://docs.podman.io/en/latest/markdown/podman-history.1.html), [podman-image-inspect(1)](https://docs.podman.io/en/latest/markdown/podman-image-inspect.1.html) (Part 1)
- [podman-push(1)](https://docs.podman.io/en/latest/markdown/podman-push.1.html): pushing, `--format` (Parts 2–3)
- [OCI image specification](https://github.com/opencontainers/image-spec): manifests, configurations, layers and digests, compressed and unpacked (Concepts, Part 2)
- [OCI distribution specification](https://github.com/opencontainers/distribution-spec/blob/main/spec.md): tags list, manifests, `HEAD` on a blob, uploads, mounting a blob from another repository (Concepts, Parts 2–3)
- [Distribution registry](https://distribution.github.io/distribution/): the registry `reg1` runs, and its `_catalog` endpoint (Concepts)
- [Docker build cache](https://docs.docker.com/build/cache/): a changed step rebuilds every later step (Concepts)
- [OCI image specification, descriptors](https://github.com/opencontainers/image-spec/blob/main/descriptor.md): digest and size in each reference, content from sources you don't trust (Concepts)
- [Distribution documentation, registry interface version 2](https://distribution.github.io/distribution/spec/api/): why version 2 replaced version 1 (Concepts)
- [Reproducible Builds, definition](https://reproducible-builds.org/docs/definition/) and [SOURCE_DATE_EPOCH](https://reproducible-builds.org/docs/source-date-epoch/): identical results bit by bit, and a fixed build date (Part 1)
