# Vendored UI libraries

PYITE runs with no internet connection after it is built (Gitea #955). The UI's
JavaScript libraries are therefore shipped here and served by the labctl UI server,
never loaded from a CDN at runtime.

Each folder holds one pinned release, unchanged from its npm tarball, with its license.
`MANIFEST.sha256` lists the sha256 of every file; `labctl/tests/test_ui_offline.py`
checks it, and fails if a `labctl/ui` page refers to an outside host.

| Folder | npm package | License | Files taken from the tarball |
|---|---|---|---|
| `cytoscape-3.30.2` | `cytoscape@3.30.2` | MIT | `dist/cytoscape.min.js` |
| `marked-12.0.2` | `marked@12.0.2` | MIT | `marked.min.js` |
| `js-yaml-4.1.0` | `js-yaml@4.1.0` | MIT | `dist/js-yaml.min.js` |
| `dockview-core-8.8.3` | `dockview-core@8.8.3` | MIT | `dist/dockview-core.min.js` |
| `katex-0.19.1` | `katex@0.19.1` | MIT | `dist/katex.min.js`, `dist/katex.min.css`, `dist/fonts/*` |
| `mermaid-11.4.1` | `mermaid@11.4.1` | MIT | `dist/mermaid.min.js` |
| `xterm-6.0.0` | `@xterm/xterm@6.0.0` | MIT | `lib/xterm.js`, `css/xterm.css` |
| `xterm-addon-fit-0.11.0` | `@xterm/addon-fit@0.11.0` | MIT | `lib/addon-fit.js` |

## Where they came from (2026-12-16)

Each tarball was downloaded from `https://registry.npmjs.org/<package>/-/<name>-<version>.tgz`
and matched the registry's `dist.integrity` (sha512). The files taken from it are
byte-identical to the CDN copies the pages loaded before, whose SRI hashes they matched.

| Tarball | sha256 |
|---|---|
| `cytoscape-3.30.2.tgz` | `8e9bfaaf9f5f461642355b0d17c6cf1d0d58c5cb9e00ac983e2d242fd1cfb928` |
| `marked-12.0.2.tgz` | `6cfd2d09c6bce2541558a1547e5f3b9895ed743f0d287536ff2280e318e8a074` |
| `js-yaml-4.1.0.tgz` | `0dae332559cf22b21c26ea70e732afd8303ff99412f9c3d9d209faa8882cf2ca` |
| `dockview-core-8.8.3.tgz` | `8800cf3eb490e761c7b4bf710645dbe659f406a801b5f06f49be33e9fb73201c` |
| `katex-0.19.1.tgz` | `24da5a599eb2fcede2e270b99a6ff48bca816beecc95feeb84e8cccbd1bb34fd` |
| `mermaid-11.4.1.tgz` | `ec7b61b391aaa24bf666fd20e48d0a626eeb4a95b95bc6b3016a122d7f0bc2af` |
| `xterm-6.0.0.tgz` | `908e66e04af6c8dc6b00dd3b54de088e2e81e5ed866284fd6c2fb3c2d1c7a3f6` |
| `addon-fit-0.11.0.tgz` | `26003b4517a132b64e4ff228fd88a5fda3fff5e606c76093f6dcff772e9ecec0` |

## Updating one

1. Download the new tarball from the npm registry and check it against `dist.integrity`.
2. Put its files in a new `<name>-<version>` folder with its license; delete the old folder.
3. Change the `vendor/...` paths in the `labctl/ui/*.html` pages.
4. Regenerate the manifest from this folder:
   `find . -type f ! -name MANIFEST.sha256 ! -name README.md | sed 's|^\./||' | LC_ALL=C sort | xargs shasum -a 256 > MANIFEST.sha256`
5. Update this README and `docs/THIRD_PARTY.md`.
