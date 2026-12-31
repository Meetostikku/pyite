#!/usr/bin/env bash
# Install PYITE on macOS or Linux without git: one command.
#   curl -fsSL https://github.com/Meetostikku/pyite/releases/latest/download/get-pyite.sh | bash
# It downloads the newest release (or PYITE_VERSION=0.3.2), checks its sha256, puts it in ~/PYITE (or
# PYITE_HOME), links the pyite command into ~/.local/bin, and runs `pyite up`, which asks a few questions
# (machine size, lab versions, areas, lesson videos) and sets up the VM. Options after `bash -s --` go to
# pyite up, e.g. `| bash -s -- --yes`. The download is the only time it needs the internet besides the
# VM's own install; after that PYITE runs offline (lesson videos stream unless downloaded).
set -euo pipefail
RELEASES="${PYITE_RELEASES:-https://github.com/Meetostikku/pyite/releases}"
HOME_DIR="${PYITE_HOME:-$HOME/PYITE}"
BIN="${PYITE_BIN:-$HOME/.local/bin}"
say() { printf '%s\n' "$*"; }
die() { printf '%s\n' "$*" >&2; exit 1; }

command -v curl >/dev/null || die "Installing PYITE needs curl."
case "$(uname -s)" in
  Darwin)
    if ! command -v limactl >/dev/null; then
      if command -v brew >/dev/null; then say "PYITE's VM runs on Lima: brew install lima"; brew install lima
      else die "PYITE's VM runs on Lima. Install Homebrew (https://brew.sh), then run this again; or: brew install pyite (docs/INSTALL.md)."; fi
    fi ;;
  Linux) ;;   # vm/up.sh checks KVM and installs QEMU and Lima itself (with sudo)
  *) die "This installer is for macOS and Linux. On Windows, use PYITE-Setup.exe or winget install PYITE (docs/INSTALL.md)." ;;
esac

if [[ -e "$HOME_DIR/.git" ]]; then die "$HOME_DIR is a git checkout: update it with git pull, then ./vm/up.sh."; fi
if [[ -n "${PYITE_VERSION:-}" ]]; then v="${PYITE_VERSION#v}"; else
  url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "$RELEASES/latest")" || die "Can't reach $RELEASES (no internet?)"
  v="${url##*/}"; v="${v#v}"
fi
[[ "$v" =~ ^[0-9][0-9A-Za-z.+-]*$ ]] || die "Can't tell which release to install (got '$v')."
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
tgz="pyite-${v}.tar.gz"
say "Downloading PYITE ${v} (about 40 MB)."
curl -fSL --progress-bar -o "$tmp/$tgz" "$RELEASES/download/v${v}/${tgz}"
curl -fsSL -o "$tmp/$tgz.sha256" "$RELEASES/download/v${v}/${tgz}.sha256"
(cd "$tmp" && if command -v sha256sum >/dev/null; then sha256sum -c --quiet "$tgz.sha256"; else shasum -a 256 -c -s "$tgz.sha256"; fi) \
  || die "The download's checksum is wrong, so nothing was installed. Try again later."
tar -xzf "$tmp/$tgz" -C "$tmp"
bash "$tmp/pyite-${v}/packaging/pyite-sync.sh" "$tmp/pyite-${v}" "$HOME_DIR"
mkdir -p "$BIN"
ln -sf "$HOME_DIR/packaging/pyite" "$BIN/pyite"
say "The pyite command is in $BIN."
case ":$PATH:" in *":$BIN:"*) ;; *) say "  Add it to your PATH to type just pyite: export PATH=\"$BIN:\$PATH\" (in ~/.zshrc or ~/.bashrc)" ;; esac
say ""
# piped into bash, stdin is the script: the questions read the terminal instead
if [[ ! -t 0 ]] && { : </dev/tty; } 2>/dev/null; then exec "$HOME_DIR/packaging/pyite" up "$@" </dev/tty; fi
exec "$HOME_DIR/packaging/pyite" up "$@"
