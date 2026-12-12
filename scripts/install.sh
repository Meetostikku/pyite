#!/usr/bin/env bash
# Provision a Linux host (the Lima VM, a cloud VM, or bare metal) as a PYITE lab host.
# Idempotent: safe to re-run after a git pull.
#   sudo bash scripts/install.sh            # everything
#   PYITE_SKIP_PULL=1 sudo bash ...      # skip image pulls
#   PYITE_SKIP_EDGESHARK=1 sudo bash ... # skip Edgeshark
#   sudo bash scripts/install.sh --no-srlinux    # FRR only: no SR Linux image, its labs aren't listed
#   sudo bash scripts/install.sh --with-srlinux  # put SR Linux back
#   sudo bash scripts/install.sh --size L        # record this machine's size (S M L XL XXL, or PYITE_SIZE=L);
#                                                #   on a Mac, ./vm/up.sh --size L sizes the VM and passes it on
# Both choices are kept in /etc/pyite/settings.yaml, so a plain re-run doesn't change them.
set -euo pipefail

SRL="" SIZE="${PYITE_SIZE:-}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-srlinux) SRL=off ;;
    --with-srlinux) SRL=on ;;
    --size) SIZE="${2:-}"; shift ;;
    --size=*) SIZE="${1#--size=}" ;;
    *) echo "unknown option: $1 (use --no-srlinux, --with-srlinux or --size S|M|L|XL|XXL)"; exit 2 ;;
  esac
  shift
done
[[ -n "${PYITE_NO_SRLINUX:-}" && -z "$SRL" ]] && SRL=off

REPO="$(cd "$(dirname "$0")/.." && pwd)"
TARGET_USER="${SUDO_USER:-$(logname 2>/dev/null || echo root)}"
log() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

[[ $EUID -eq 0 ]] || { echo "run with sudo"; exit 1; }
export DEBIAN_FRONTEND=noninteractive

log "Base packages"
apt-get update -qq
apt-get install -y -qq curl jq tcpdump iproute2 python3 python3-yaml ca-certificates gnupg >/dev/null
# tshark decodes captures in the UI; answer its setuid question up front so the install stays non-interactive
echo "wireshark-common wireshark-common/install-setuid boolean false" | debconf-set-selections
apt-get install -y -qq tshark >/dev/null
# MPLS / VRF kernel modules live in modules-extra on Ubuntu cloud kernels. The cloud image's
# linux-virtual meta package upgrades the kernel *without* them, so a later kernel update silently
# breaks every mpls/srmpls/VRF lab. linux-image-generic pulls the matching extras with each new kernel.
apt-get install -y -qq "linux-modules-extra-$(uname -r)" linux-image-generic >/dev/null \
  || echo "WARNING: could not install linux-modules-extra-$(uname -r): MPLS, SR-MPLS and VRF labs will not work" >&2

log "One clock controller: Lima's guest agent"
# Inside Lima the guest agent steps the clock to the host's whenever it drifts ~100 ms. timesyncd
# slewing towards an NTP server across Lima's user network fights it: the kernel frequency pins at
# +-500 ppm and the clock jumps twice a minute (Gitea #30). Outside Lima, keep timesyncd.
if systemctl is-active --quiet lima-guestagent 2>/dev/null; then
  timedatectl set-ntp false 2>/dev/null || systemctl disable --now systemd-timesyncd 2>/dev/null || true
  python3 - <<'EOF' || true
import ctypes, ctypes.util   # put back the frequency and tick timesyncd or a lab left (as labctl's clock_reset)
L = ctypes.c_long
class Timex(ctypes.Structure):
    _fields_ = [("modes", ctypes.c_uint)] + [(n, L) for n in ("offset", "freq", "maxerror", "esterror")] + \
               [("status", ctypes.c_int)] + [(n, L) for n in ("constant", "precision", "tolerance", "sec", "usec", "tick")] + \
               [(f"pad{i}", L) for i in range(20)]
ctypes.CDLL(ctypes.util.find_library("c")).adjtimex(ctypes.byref(Timex(modes=0x4002, freq=0, tick=10000)))
EOF
fi

log "Kernel modules and sysctls for MPLS, SRv6 and VRFs"
# The lists live in scripts/host/ (one place: labctl start reads them too and warns when this VM differs)
install -m 644 "$REPO/scripts/host/pyite-modules.conf" /etc/modules-load.d/pyite.conf
while read -r m; do
  case "$m" in ''|\#*) continue ;; esac
  modprobe "$m" 2>/dev/null || echo "WARNING: kernel module $m unavailable for $(uname -r): install linux-modules-extra-$(uname -r)" >&2
done < "$REPO/scripts/host/pyite-modules.conf"
install -m 644 "$REPO/scripts/host/90-pyite.conf" /etc/sysctl.d/90-pyite.conf
sysctl -q --system || true

if ! command -v containerlab >/dev/null || ! command -v docker >/dev/null; then
  log "Docker + containerlab"
  curl -sL https://containerlab.dev/setup | bash -s "all"
fi
usermod -aG docker,clab_admins "$TARGET_USER" 2>/dev/null || usermod -aG docker "$TARGET_USER"

# Lab containers resolve IPv4 first (Gitea #666). Lima's DNS service answers IPv6 (AAAA) lookups of some
# names with "server failure", and Alpine-based images (the FRR image's build too) then fail the whole
# lookup. scripts/dns-ipv4.py answers AAAA itself with "no address" and passes everything else to this
# host's own resolver, so lookups still follow the host's DNS settings.
log "Container DNS (IPv4 first)"
BRIDGE_IP="$(ip -4 -o addr show docker0 2>/dev/null | awk '{print $4}' | cut -d/ -f1)"; BRIDGE_IP="${BRIDGE_IP:-172.17.0.1}"
UPSTREAM_DNS="$(awk '/^nameserver/ {print $2; exit}' /etc/resolv.conf)"; UPSTREAM_DNS="${UPSTREAM_DNS:-127.0.0.53}"
cat > /etc/systemd/system/pyite-dns.service <<EOF
[Unit]
Description=PYITE container DNS (IPv4 first)
After=network-online.target
Before=docker.service

[Service]
ExecStart=/usr/bin/python3 $REPO/scripts/dns-ipv4.py $BRIDGE_IP $UPSTREAM_DNS
Restart=always
RestartSec=2

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable pyite-dns >/dev/null 2>&1
systemctl restart pyite-dns
DAEMON=/etc/docker/daemon.json
[[ -s "$DAEMON" ]] || echo '{}' > "$DAEMON"
if [[ "$(jq -c '.dns // empty' "$DAEMON")" != "[\"$BRIDGE_IP\"]" ]]; then
  jq --arg ip "$BRIDGE_IP" '.dns = [$ip]' "$DAEMON" > "$DAEMON.new" && mv "$DAEMON.new" "$DAEMON"
  echo "Docker restarts to use it: running labs stop."
  systemctl restart docker
fi

log "Settings"
SETTINGS=/etc/pyite/settings.yaml
mkdir -p /etc/pyite
[[ -f "$SETTINGS" ]] || printf '# PYITE host settings (scripts/install.sh writes this)\n' > "$SETTINGS"
[[ -n "$SRL" ]] && python3 "$REPO/scripts/pyite-settings.py" "$SETTINGS" srl "$SRL"
[[ -n "$SIZE" ]] && { python3 "$REPO/scripts/pyite-settings.py" "$SETTINGS" size "$SIZE" >/dev/null || exit 1; }
chmod 644 "$SETTINGS"
python3 "$REPO/scripts/pyite-settings.py" "$SETTINGS"

log "labctl"
ln -sf "$REPO/labctl/labctl" /usr/local/bin/labctl
[[ -x "$REPO/labctl/labctl" ]] || chmod +x "$REPO/labctl/labctl"   # the repo mount is read-only on Lima hosts (#66)

log "Lab images"
for img in frr host docker kube voip; do docker build -q -t "pyite/$img:latest" "$REPO/images/$img" >/dev/null; done
if [[ -z "${PYITE_SKIP_PULL:-}" ]]; then
  python3 - "$REPO/images.yaml" <<'EOF' | while read -r img; do echo "pull $img"; docker pull -q "$img" >/dev/null; done
import sys, yaml
off = set((yaml.safe_load(open("/etc/pyite/settings.yaml")) or {}).get("kinds_off") or [])
for k, v in yaml.safe_load(open(sys.argv[1]))["kinds"].items():
    if v.get("pull", True) and k not in off:
        print(v["image"])
EOF
fi

if [[ -z "${PYITE_SKIP_EDGESHARK:-}" ]]; then
  log "Edgeshark (live captures into Wireshark, UI on :5001)"
  # pinned copy of upstream's compose file (image digests), not GitHub's main branch
  DOCKER_DEFAULT_PLATFORM='' docker compose -f "$REPO/vm/edgeshark-compose.yaml" -p edgeshark up -d >/dev/null 2>&1 \
    || echo "warn: edgeshark did not start (optional)"
fi

if [[ -d /run/systemd/system && -z "${PYITE_SKIP_UI_SERVICE:-}" ]]; then
  # The web UI as a service, so it is up whenever the VM is (user, Dec 7: "the ui should always launch
  # with the start of the VM"). It waits for the repo mounts (Lima mounts /pyite after boot) and for
  # Docker. Listens on 127.0.0.1:8080, which Lima forwards to the host. vm/up.ps1 replaces this unit
  # on Windows with one that listens for the Windows host (PYITE_UI_HOSTS, --host 0.0.0.0).
  log "Web UI service (pyite-ui, starts with the VM)"
  cat > /etc/systemd/system/pyite-ui.service <<UNIT
[Unit]
Description=PYITE web UI
After=network-online.target docker.service
Wants=network-online.target
RequiresMountsFor=$REPO

[Service]
WorkingDirectory=$REPO
ExecStart=/usr/local/bin/labctl ui
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload
  systemctl enable pyite-ui >/dev/null 2>&1
  systemctl restart pyite-ui || echo "warn: the web UI service did not start (journalctl -u pyite-ui)"
fi

log "Done. Try: labctl list   |   web UI: http://localhost:8080 (service pyite-ui)"
