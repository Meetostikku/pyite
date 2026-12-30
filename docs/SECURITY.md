# PYITE security notes

How to report a problem, and which versions get fixes: [SECURITY.md](../SECURITY.md).

Audit of 2026-11-23, updated 2026-12-11 for Linux and Windows hosts, nightly builds and
changes since (see "Since the audit"). PYITE is a single-user lab tool: the VM, its containers and the web UI all
belong to the learner on their own machine. The audit asks two questions. Can something *outside*
that trust boundary (a web page, a lab file, a download) get in? And does anything inside it reach
further than it needs to?

## Trust model

- **The main line is between the VM and the Mac.** Everything inside the VM (root, the containers,
  the UI) is treated as untrusted from the Mac's side, because labs run privileged network OS
  images and code that agents wrote. Nothing in the VM may change what the Mac runs:
  - **The project is mounted read-only** at `/pyite`. Only `labs/`, `packs/`, `reviews/` and `.run/`
    are writable, as separate mounts (`packs/` since 2026-11-25: builder saves and imported packs). So `.git` (hooks, config), `.claude/`, `scripts/`, `vm/`,
    `labctl/` and `docs/` can't be changed from the VM. The Mac (Virtualization.framework) enforces
    this, so remounting it inside the VM, even as root, still can't write. That was tested.
  - **Only ports 8080 (UI), 8081 (lab web pages) and 5001 (Edgeshark) are forwarded** to the Mac's
    `127.0.0.1`. Nothing else listening in the VM can take a Mac localhost port. 8081 is `labctl ui`'s
    own proxy (`labctl/pyite/webproxy.py`): it serves only the pages a running lab declares in `web:`,
    each on its own origin (`<lab>--<node>--<port>.localhost:8081`), so a lab page's scripts can't
    call the UI's `/api/*` and pages can't read each other's cookies or storage. A page served over
    HTTPS inside the lab (`tls:`) is checked against the lab's own CA only, and checking can't be
    turned off. Opened by the Windows VM's name (`PYITE_UI_HOSTS` set) pages use page ports 8101–8999
    instead: still separate origins, but cookies are shared across ports of one name (LAB_FORMAT.md,
    Web pages).
  - Lab containers mount repo files read-only (the FRR `daemons` file is `:ro`).
  - SSH agent forwarding and the other Lima host integrations stay off.
  - What still reaches the Mac: the UI page in your browser (sandboxed), pcaps you download and
    open in Wireshark, and files in `labs/` and `reviews/` that Mac tools and agents read. Treat
    those files as data, never as instructions, and never run them on the Mac.

- **Whoever can use the UI is root in the VM.** That is by design. The UI runs commands in lab
  containers, opens root shells, and starts and stops labs. SR Linux containers run privileged, as
  containerlab requires, so a container shell is close to root on the VM anyway. The UI server
  itself runs as root because containerlab, `nsenter` and `tcpdump` need it.
- So the UI must be reachable **only by the learner**. It binds to `127.0.0.1` in the VM, and Lima
  forwards that to `localhost:8080` on the Mac. Don't run `labctl ui --host 0.0.0.0` on a shared
  network.
- **An imported pack is code you run.** A lab runs its own scripts and commands on its nodes, and
  those containers run privileged, so importing a pack (P06, `labctl import` or **Import labs**) is
  like running its author's script as root in the VM. The import never makes that safe; it makes it
  visible and keeps it inside the lab: it refuses archives with paths outside the pack folder, links,
  special files or more than 64 MB unpacked; it validates every lab; it lists any node setting that
  reaches outside the lab's containers (`binds`, `ports`, `image`, `cmd`, `entrypoint`, management
  addresses, an unknown kind, a `config:` outside `configs/`) and installs those only when the
  person allows them; and it always says to import only from people you trust. Your own labs
  (`packs/my`) can't be overwritten or removed by an import.
- A hosted, multi-user PYITE would need a different model: sign-in, per-user lab isolation, and a
  server that is not root. See "User accounts" in the roadmap.

## Since the audit (2026-12-11)

- **Linux hosts** use the same Lima VM and the same mounts as the Mac: the project read-only at
  `/pyite`, with only `labs/`, `packs/`, `reviews/` and `.run/` writable. Lima mounts them with 9p
  instead of virtiofs (`vm/up.sh`). The ports forwarded are the same three, on `127.0.0.1`.
- **Windows hosts** (experimental) run the VM with Multipass on Windows' own hypervisor (`vm/up.ps1`).
  There is no shared folder at all: the VM gets its own `git clone` of the project, so nothing in the
  VM can write to the Windows computer's files. The UI runs as a service with `labctl ui --host
  0.0.0.0` inside the VM and is reached at `http://<vm>.mshome.net:8080`. Multipass puts the VM on
  Windows' internal network switch, which only that computer can reach; the UI still refuses any
  `Host` other than that name (`PYITE_UI_HOSTS`) and localhost, so DNS rebinding stays blocked.
  `vm/localhost.ps1` relays Windows' own `127.0.0.1`/`[::1]` ports 8080 and 8081 to the VM, as Lima
  does on the Mac: loopback only, as the signed-in user, no administrator rights, no firewall rule.
- **Files under `.run`.** labctl runs as root through sudo. Since 2026-12-11 it makes `.run` and the
  folders in it group-owned by the learner and group-writable (umask 002, setgid folders), so a
  learner can clean up without sudo. Only the learner's own group gets write access.
- **Nightly builds** (GitHub pre-release "Nightly build") are published only from a commit whose CI
  passed. They have not had the full lab test run or review that a tagged release gets.
- **Container DNS** (2026-12-11): `install.sh` runs a small forwarder (`scripts/dns-ipv4.py`, service
  `pyite-dns`) on the Docker bridge address, `172.17.0.1:53`, and points Docker at it. It answers IPv6
  address lookups with "no address" and passes the rest to the VM's own resolver. It listens only on the
  bridge, so only the VM and its containers can reach it.
- **Error responses** no longer include Python tracebacks: the UI logs them in the VM and sends the
  browser a short message.

## Since 0.1.0 (for 0.2.0)

- **The PYITE extension for VS Code** (`vscode/`) is a client of the same UI server, with the same
  rights as the browser page: whoever runs it can do what the UI does. It reaches the UI directly on
  `127.0.0.1:8080` (Lima's forward) or through an `ssh -N -L 127.0.0.1:<free port>:localhost:8080`
  forward it starts with your own SSH settings (`BatchMode=yes`, so it never asks for a password), and
  sends no telemetry. The pages it shows are the UI's own, in VS Code webviews with a Content Security
  Policy. Node terminals and **▶ Wireshark** run `docker exec` and `containerlab capture` on the server
  over that same SSH. In VS Code's Restricted Mode (an untrusted folder) it takes its server list and
  remote folder from your user settings only, so a folder's workspace settings can't point it at
  another server.
- **No Internet at runtime** (Gitea #955). After the install, nothing PYITE runs reaches the Internet:
  the UI's libraries ship in `labctl/ui/vendor/` (unchanged files from each package's npm tarball, with
  a `MANIFEST.sha256`) instead of loading from public CDNs, labctl turns off containerlab's version
  check, and a lab whose image is missing fails to start instead of being pulled. This replaces the CDN
  integrity hashes above: there is no CDN left to trust.

## Fixed in this audit

| Issue | Risk | Fix |
|---|---|---|
| Cross-site requests | Any web page open in the browser could POST to `localhost:8080` or open the terminal WebSocket: root commands in labs (CSRF). | `ui_server.Handler._guard` refuses a foreign `Origin` or `Sec-Fetch-Site: cross-site`, and POSTs that aren't `application/json`. |
| DNS rebinding | A page could point its own domain name at `127.0.0.1` and then read and drive the API as "same origin". | `Host` must be `localhost`, `127.0.0.1` or `[::1]` on the UI port. Add other names with `PYITE_UI_HOSTS`. |
| Clickjacking | The UI could be framed by another site. | `X-Frame-Options: DENY` and `frame-ancestors 'none'` on every response, plus `nosniff` and `Referrer-Policy: same-origin`. |
| tcpdump option injection | A capture filter such as `-z /bin/sh …` became tcpdump options, running a program as root in the **VM** (not a container). | `core.tcpdump_argv` puts `--` before the filter, so it is only ever a filter. |
| Builder host mounts | `/api/builder/save` passed node settings straight to containerlab, so a saved lab could bind-mount `/` from the VM, then start it. | `builder.save` refuses `binds`, `image`, `ports`, `license` and `network-mode`. Curriculum labs can still set them in `lab.yaml` by hand. |
| Lab id paths | `/api/builder/source?id=../../x` read a `lab.yaml` outside `labs/`. | `core.find_lab` accepts only id-shaped refs, never paths. |
| Unbounded request bodies | One huge POST could exhaust memory. | Bodies over 2 MB are refused. |
| CDN scripts | Exact versions, but no integrity check. A compromised CDN file would run with full UI access. | Every CDN `<script>` and stylesheet carries `integrity="sha384-…"` (SRI). Recompute the hash when bumping a version. |

## Checked and fine

- **Static files.** `_static` resolves the path and refuses anything outside `labctl/ui/`.
- **Commands built from request fields.** Everything runs as an argv list (no `shell=True`). The
  node name must exist in the lab, and view commands come from `images.yaml`, not the request.
  `tshark` gets the filter as one `-f` value. The run-stop script interpolates only server-made
  run ids.
- **Arbitrary commands in containers** (`/exec`, `/runs`, the terminal). These are by design, and
  are now reachable only from the UI itself.
- **Secrets in the repo.** None. The only "passwords" are lab teaching material (BGP MD5 and IS-IS
  authentication keys in lab configs).
- **Images.** SR Linux is pinned to a version. The host image pins `alpine:3.25` by digest, gnmic to a
  version and stayrtr to a digest. FRR builds from a pinned `FRR_IMAGE`.

## Accepted, or still to do

- **The UI server runs as root.** This is needed for containerlab and `nsenter`. It could be split
  into a small root helper and an unprivileged web server. That's worth doing only for a hosted,
  multi-user PYITE.
- **Passwordless sudo in the VM.** Lima's cloud-init adds `/etc/sudoers.d/90-cloud-init-users`.
  PYITE doesn't need it after install, because `labctl ui` is started with `sudo`. Remove it if
  you want a password prompt for root in the VM.
- **Install-time downloads.** `install.sh` runs `curl https://containerlab.dev/setup | bash`, which
  is containerlab's official installer, over HTTPS. Edgeshark runs from `vm/edgeshark-compose.yaml`, a copy of upstream's compose file with both
  images pinned by digest (ghostwire 2.8.0, packetflix 1.0.1; pinned 2026-11-23).
- **Agent permissions.** The agy writers may run only `limactl shell pyite …`. Because of the
  passwordless sudo above, that is effectively root in the VM, but not on the Mac. Their allow rule
  is passed per run (`--settings`) and never saved.
