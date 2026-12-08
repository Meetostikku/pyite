#!/usr/bin/env bash
# Create (or start) the PYITE Lima VM on macOS or Linux and provision it.
# macOS runs it with Apple's Virtualization.framework (brew install lima first). Linux runs it with
# QEMU and KVM: up.sh checks KVM, and installs QEMU (apt) and a pinned Lima with sudo if missing.
#   ./vm/up.sh               # new VM: size M (16 GB, 8 CPUs), or smaller if this machine can't spare it
#   ./vm/up.sh --size L        # S M L XL XXL (or PYITE_SIZE=L); on an existing VM this resizes it,
#                              #   which restarts the VM (running labs stop; labs and progress are kept)
#   PYITE_NO_SRLINUX=1 ./vm/up.sh   # FRR only
# Sizes are in docs/MACHINE_SIZES.md. A size that would leave the host less than a quarter of its
# memory is refused.
set -euo pipefail

NAME="${PYITE_VM:-pyite}"
HOST_OS="$(uname -s)"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SIZE="${PYITE_SIZE:-}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --size) SIZE="${2:-}"; shift ;;
    --size=*) SIZE="${1#--size=}" ;;
    *) echo "unknown option: $1 (use --size S|M|L|XL|XXL)"; exit 2 ;;
  esac
  shift
done
SIZE="$(printf '%s' "$SIZE" | tr '[:lower:]' '[:upper:]')"

# name, VM memory (GB), VM CPUs: the same table as labctl/pyite/resources.py SIZES (a test checks it)
SIZES="S:8:4 M:16:8 L:24:12 XL:48:24 XXL:64:32"
size_field() { local s; for s in $SIZES; do [[ "${s%%:*}" == "$1" ]] && { echo "$s" | cut -d: -f"$2"; return; }; done; }

if [[ -n "${PYITE_HOST_GB:-}" ]]; then     # tests: pretend to be another machine
  HOST_GB="$PYITE_HOST_GB"; HOST_CPUS="${PYITE_HOST_CPUS:-8}"
elif [[ "$(uname)" == Darwin ]]; then
  HOST_GB=$(( $(sysctl -n hw.memsize) / 1073741824 )); HOST_CPUS=$(sysctl -n hw.ncpu)
else
  HOST_GB=$(( $(awk '/MemTotal/ {print $2}' /proc/meminfo) / 1048576 )); HOST_CPUS=$(nproc)
fi
# the largest size that leaves the host a third of its memory (suggested), or a quarter (allowed)
largest() { local s best=""; for s in $SIZES; do (( $(echo "$s" | cut -d: -f2) * $1 <= HOST_GB * $2 )) && best="${s%%:*}"; done; echo "$best"; }
SUGGEST="$(largest 3 2)"; MAXOK="$(largest 4 3)"

if [[ -n "$SIZE" ]]; then
  [[ -n "$(size_field "$SIZE" 2)" ]] || { echo "unknown size '$SIZE': use S, M, L, XL or XXL"; exit 2; }
  if (( $(size_field "$SIZE" 2) * 4 > HOST_GB * 3 )); then
    echo "Size $SIZE gives the VM $(size_field "$SIZE" 2) GB, and this machine has ${HOST_GB} GB:"
    echo "that leaves too little for the host. The largest size it takes is ${MAXOK:-none}${SUGGEST:+ (suggested: $SUGGEST)}."
    exit 1
  fi
fi
# PYITE_MEMORY / PYITE_CPUS still set raw numbers, for a VM outside the size table
pick="${SIZE:-M}"
[[ -z "$SIZE" && -n "$SUGGEST" && "$SUGGEST" == S ]] && pick=S
[[ -z "$SUGGEST" && -z "$SIZE" ]] && pick=S
MEMORY="${PYITE_MEMORY:-$(size_field "$pick" 2)}"
CPUS="${PYITE_CPUS:-$(size_field "$pick" 3)}"
# never more CPUs than three quarters of the host's
(( CPUS * 4 > HOST_CPUS * 3 )) && CPUS=$(( HOST_CPUS * 3 / 4 > 2 ? HOST_CPUS * 3 / 4 : 2 ))

# The VM sees the project read-only, so nothing in it (root, or a container that escapes) can change
# files the Mac runs: .git hooks and config, .claude settings, scripts, labctl. Only the folders the
# VM writes are writable: labs/ (course edits), packs/ (builder saves, imported packs), reviews/
# (review reports), .run/ (lab state).
mounts_json() {
  local m="{\"location\":\"${REPO}\",\"mountPoint\":\"/pyite\",\"writable\":false${RO_MOUNT_EXTRA:-}}"
  for d in labs packs reviews .run; do
    mkdir -p "${REPO}/${d}"
    m+=",{\"location\":\"${REPO}/${d}\",\"mountPoint\":\"/pyite/${d}\",\"writable\":true}"
  done
  echo "[${m}]"
}

# Linux: Lima runs the VM with QEMU, which needs KVM (hardware virtualization) to be usable.
LIMA_VERSION=2.3.0   # installed on Linux when limactl is missing; sha256 from the release's SHA256SUMS
lima_sha256() {
  case "$1" in
    x86_64)  echo cc8ba97f1c801b899f7c9eda9919dfc4ce4fa2c140c53e5add15aa2d0a1936f9 ;;
    aarch64) echo 7e295d243d9b9439fa05628500daff4371a6861cc7e995ac4af4a0781f736cc6 ;;
  esac
}

linux_check_kvm() {
  if [[ ! -e /dev/kvm ]]; then
    cat <<'EOF'
This machine has no /dev/kvm, so it can't run the PYITE VM at a usable speed.
Turn on hardware virtualization in the BIOS/UEFI setup ("Intel VT-x" / "Virtualization Technology",
or "AMD-V" / "SVM Mode"), boot again, and rerun ./vm/up.sh.
If it is already on, load the KVM module: sudo modprobe kvm_intel   (or kvm_amd on AMD).
If this Linux is itself a VM, turn on nested virtualization for it in the hypervisor that runs it.
EOF
    exit 1
  fi
  if [[ ! -r /dev/kvm || ! -w /dev/kvm ]]; then
    local grp; grp="$(stat -c %G /dev/kvm 2>/dev/null || echo kvm)"
    echo "KVM is on, but your user can't use /dev/kvm. Add yourself to its group (${grp}),"
    echo "log out and back in, then rerun ./vm/up.sh:"
    echo "  sudo usermod -aG ${grp} \"\$USER\""
    exit 1
  fi
}

# Installs what Lima needs on Linux: QEMU for this CPU, its UEFI firmware, qemu-img, ssh, and Lima itself.
linux_install_deps() {
  local arch qemu apt_pkgs need_lima="" missing=() other=() p
  arch="$(uname -m)"
  case "$arch" in
    x86_64|amd64)  arch=x86_64;  qemu="qemu-system-x86_64"
                   apt_pkgs="qemu-system-x86 qemu-utils ovmf"
                   other=("Fedora:   qemu-system-x86-core qemu-img edk2-ovmf"
                          "Arch:     qemu-system-x86 qemu-img edk2-ovmf"
                          "openSUSE: qemu-x86 qemu-tools qemu-ovmf-x86_64") ;;
    aarch64|arm64) arch=aarch64; qemu="qemu-system-aarch64"
                   apt_pkgs="qemu-system-arm qemu-utils qemu-efi-aarch64"
                   other=("Fedora:   qemu-system-aarch64-core qemu-img edk2-aarch64"
                          "Arch:     qemu-system-aarch64 qemu-img edk2-aarch64"
                          "openSUSE: qemu-arm qemu-tools qemu-uefi-aarch64") ;;
    *) echo "PYITE needs an x86_64 or arm64 (aarch64) machine; this one is ${arch}."; exit 1 ;;
  esac
  command -v limactl >/dev/null || need_lima=1

  if command -v apt-get >/dev/null && command -v dpkg-query >/dev/null; then
    for p in $apt_pkgs openssh-client ${need_lima:+curl ca-certificates}; do
      dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q 'ok installed' || missing+=("$p")
    done
    if (( ${#missing[@]} )); then
      echo "The PYITE VM runs on QEMU. Installing with sudo (apt): ${missing[*]}"
      sudo apt-get update
      sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "${missing[@]}"
    fi
  else
    command -v "$qemu" >/dev/null || missing+=("$qemu")
    command -v qemu-img >/dev/null || missing+=(qemu-img)
    command -v ssh >/dev/null || missing+=(ssh)
    [[ -n "$need_lima" ]] && ! command -v curl >/dev/null && missing+=(curl)
    if (( ${#missing[@]} )); then
      echo "The PYITE VM runs on QEMU, and this machine is missing: ${missing[*]}."
      echo "up.sh installs them itself only on Ubuntu/Debian. Install these with your package manager, then rerun ./vm/up.sh:"
      printf '  %s\n' "${other[@]}"
      echo "  (plus openssh-clients${need_lima:+ and curl} if not installed)"
      exit 1
    fi
  fi

  if [[ -n "$need_lima" ]]; then
    local tgz="lima-${LIMA_VERSION}-Linux-${arch}.tar.gz" tmp
    tmp="$(mktemp -d)"
    echo "Installing Lima ${LIMA_VERSION} into /usr/local with sudo."
    curl -fsSL -o "${tmp}/${tgz}" "https://github.com/lima-vm/lima/releases/download/v${LIMA_VERSION}/${tgz}"
    if ! echo "$(lima_sha256 "$arch")  ${tmp}/${tgz}" | sha256sum -c --quiet -; then
      echo "The Lima download's checksum is wrong, so it was not installed. Try again later."
      rm -rf "$tmp"; exit 1
    fi
    sudo tar -C /usr/local -xzf "${tmp}/${tgz}"
    rm -rf "$tmp"
    export PATH="/usr/local/bin:${PATH}"; hash -r
  fi
}

if [[ "$HOST_OS" == Linux ]]; then
  linux_check_kvm
  linux_install_deps
  # Lima 2.3's virtiofs on Linux hosts is experimental (and needs virtiofsd), so mounts use 9p.
  # The read-only repo mount would default to 9p's "fscache", which can keep serving stale copies of
  # files edited on the host; "mmap" (the default for writable mounts) sees host edits.
  RO_MOUNT_EXTRA=',"9p":{"cache":"mmap"}'
  VM_TYPE_SET=' | .vmType="qemu" | .mountType="9p"'
fi

command -v limactl >/dev/null || { echo "Install Lima first: brew install lima"; exit 1; }

if limactl list -q 2>/dev/null | grep -qx "$NAME"; then
  if [[ -n "$SIZE" ]]; then
    read -r cur_cpus cur_mem < <(limactl list "$NAME" --format '{{.CPUs}} {{.Memory}}')
    if [[ "$cur_cpus" != "$CPUS" || "$cur_mem" != $(( MEMORY * 1073741824 )) ]]; then
      echo "Resizing ${NAME} to ${SIZE} (${MEMORY} GB, ${CPUS} CPUs): the VM restarts and running labs stop."
      limactl stop "$NAME" >/dev/null 2>&1 || true
      limactl edit "$NAME" --tty=false --start=false --cpus "$CPUS" --memory "$MEMORY"
    fi
  fi
  # an older VM may lack a writable mount added since (packs/, 2026-11-25): add it (the VM restarts)
  want=$(mounts_json)
  have=$(limactl list "$NAME" --format '{{json .Config.Mounts}}' 2>/dev/null || echo "")
  missing_dirs=""
  for d in labs packs reviews .run; do
    grep -q "\"${REPO}/${d}\"" <<<"$have" || missing_dirs+=" ${d}/"
  done
  if [[ -n "$have" && -n "$missing_dirs" ]]; then
    echo "Updating ${NAME}'s folders (writable:${missing_dirs}): the VM restarts and running labs stop."
    limactl stop "$NAME" >/dev/null 2>&1 || true
    limactl edit "$NAME" --tty=false --start=false --set ".mounts=${want}"
  fi
  # an older VM's DNS fails every AAAA lookup, which breaks Alpine image builds (Gitea #14): fix it (the VM restarts)
  if limactl list "$NAME" --format '{{json .Config.HostResolver}}' 2>/dev/null | grep -q '"ipv6":false'; then
    echo "Turning on IPv6 lookups in ${NAME}'s DNS (docker builds need them): the VM restarts and running labs stop."
    limactl stop "$NAME" >/dev/null 2>&1 || true
    limactl edit "$NAME" --tty=false --start=false --set '.hostResolver.ipv6 = true'
  fi
  limactl start "$NAME" >/dev/null 2>&1 || true
else
  echo "Creating ${NAME}: size ${pick} (${MEMORY} GB, ${CPUS} CPUs)."
  [[ -z "$SIZE" && -n "$SUGGEST" && "$SUGGEST" != "$pick" ]] && \
    echo "  This machine (${HOST_GB} GB) could take size ${SUGGEST}: ./vm/up.sh --size ${SUGGEST} (docs/MACHINE_SIZES.md)."
  limactl start --name "$NAME" --tty=false \
    --set ".cpus=${CPUS} | .memory=\"${MEMORY}GiB\" | .mounts=$(mounts_json)${VM_TYPE_SET:-}" \
    "${REPO}/vm/pyite.yaml"
  [[ -n "${PYITE_MEMORY:-}${PYITE_CPUS:-}" ]] || SIZE="$pick"
fi

# FRR only: PYITE_NO_SRLINUX=1. The size is recorded in the VM (/etc/pyite/settings.yaml).
limactl shell "$NAME" sudo bash /pyite/scripts/install.sh ${PYITE_NO_SRLINUX:+--no-srlinux} ${SIZE:+--size "$SIZE"}

cat <<EOF

PYITE VM is ready.
  Shell into it:      limactl shell ${NAME}
  List labs:          limactl shell ${NAME} labctl list
  Web UI:             http://localhost:8080 (service pyite-ui, starts with the VM)
EOF
