# Browser labs (preview)

Three Networking 101 labs that run entirely in the learner's browser. There's no VM, no Docker and no server-side code.
A real Linux kernel runs under [v86](https://github.com/copy/v86), an x86 emulator compiled to WebAssembly. Each lab
node is a Linux network namespace, links are veth pairs, and the routers run real FRR. The page is the normal PYITE lab
UI (`labctl/ui`). A small shim, `web/backend.js`, answers its `/api/` calls from the in-browser VM.

**Preview.** This doesn't go on the public site, and the local UI doesn't change, until the maintainer says yes.

| Lab | Path |
|---|---|
| How a LAN delivers frames: Ethernet and ARP | `labs/basics-frr/ethernet-arp` |
| VLANs: access ports | `labs/switching/vlans/access` |
| Ping and traceroute | `labs/basics-frr/ping-traceroute` |

The lab list lives in `labs.json`.

## Build

```bash
.venv/bin/python browser/build.py            # image + page → browser/dist
.venv/bin/python browser/build.py --no-image # page and labs only (fast)
.venv/bin/python browser/build.py --relock   # re-resolve Alpine packages into apk.lock
```

Every download is pinned by sha256 in `pins.json` and `apk.lock`, and cached in `~/.cache/pyite-browser`. The image is
an i386 Alpine userland (3.23) with the Alpine 3.21 `linux-virt` kernel. It's served as a 9p root: `fs.json` plus
zstd-compressed, content-addressed files in `image/flat/`.

## Test

```bash
node browser/tests/serve.mjs browser/dist 8795 /try/   # static server on 127.0.0.1, bundle under /try/
node browser/tests/verify.mjs                    # strict test, Playwright Chromium
node browser/tests/ui.mjs                        # walks the real UI for each lab
```

The tests serve the bundle under `/try/`, as the site does, so a page that reaches above its own folder fails
here as well (#2780).

The strict test follows test-labs:

1. Every non-baseline check fails on the fresh lab.
2. The solution is applied.
3. Every check passes.

Baselines are recognised the way labctl recognises them: `baseline: true`, or a name starting with "Baseline:".

For Safari or any other browser, open `http://127.0.0.1:8795/try/selftest.html?report=1`. The result is written to
`tests/results/<browser>-<time>.json`.

Results on 2026-12-28 (M-series Mac):

| | Boot | ethernet-arp | vlans | ping-traceroute |
|---|---|---|---|---|
| Chromium (Playwright) | 3.7 s | 8.4 s, 7/7 | 5.2 s, 2/2 | 14.1 s, 5/5 |
| Safari | 3.3 s | 6.4 s, 7/7 | 3.6 s, 2/2 | 10.9 s, 5/5 |

The first visit downloads about 22 MB. Later visits are served by the service worker (`web/sw.js`).

## How it fits together

- `labbundle.py` turns each lab into an `up.sh` that `/usr/local/lib/pyite/lib.sh` runs in the guest. It also writes
  a JSON file of the lab's checks and solution steps for the page.
- `apisnap.py` records the read-only API answers (`api.json`) by calling the real `ui_server` routes in-process at
  build time.
- `web/vm.js` boots the emulator and owns the serial ports:
  - Serial 0 is a framed command channel (`pyite-do`).
  - Serials 1 and 2 are learner terminals.
- `web/backend.js` handles everything the lab makes live: start, reset, stop, solve, checks, exec, the views, link
  counters, runs, live capture and pcap download. It fakes the terminal WebSocket.

## Known limits

- Two terminals can be open at once. A third takes over the one used least recently.
- The topology viewer, Play, search, profiles, history, pcapng export and the Wireshark button are hidden.
- FRR is 10.5.3 (Alpine). The container labs pin 10.4. All three labs' checks pass on 10.5.3.
- A running lab uses about 1 to 1.5 GB of the computer's memory, so the index page asks for a desktop browser.
- Branded Google Chrome wasn't on the test Mac. Chromium (Playwright) stands in for it.

Third-party components are listed in `docs/THIRD_PARTY.md`.
