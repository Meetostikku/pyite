#!/usr/bin/env bash
# Create (or start) the PYITE Lima VM on macOS or Linux and provision it.
# macOS runs it with Apple's Virtualization.framework (brew install lima first). Linux runs it with
# QEMU and KVM: up.sh checks KVM, and installs QEMU (apt) and a pinned Lima with sudo if missing.
# In a terminal it asks four questions (machine size, lab versions, the VS Code extension, areas), each with a
# default, then shows a summary to confirm. On an existing VM the defaults are its current choices.
#   ./vm/up.sh                 # ask; new VM: size M (16 GB, 8 CPUs), or S if this machine can't spare it
#   ./vm/up.sh --yes           # ask nothing: take every default
#   ./vm/up.sh --size L        # S M L XL XXL (or PYITE_SIZE=L); on an existing VM this resizes it,
#                              #   which restarts the VM (running labs stop; labs and progress are kept)
#   ./vm/up.sh --no-srlinux    # FRR only (or PYITE_NO_SRLINUX=1); --with-srlinux puts SR Linux back
#   ./vm/up.sh --vscode        # build the VS Code extension from vscode/ and install it (--no-vscode: don't)
#   ./vm/up.sh --dry-run       # ask as usual, show what it would do, change nothing
#   ./vm/up.sh --no-vmguest    # leave out guest-VM lab nodes (or PYITE_VMGUEST=0); --vmguest puts them back
#   ./vm/up.sh --areas linux,automation   # only these image sets (images.yaml sets:, Gitea #1487; or PYITE_AREAS);
#                              #   default: every set but opensearch (optional). --add-areas containers adds sets to an existing VM (it only
#                              #   builds their images, asking nothing); --drop-areas telephony leaves sets out.
#                              #   --no-srlinux and --no-vmguest are the srlinux and vmguest sets.
#   ./vm/up.sh --no-nested     # keep guest-VM nodes but don't turn on nested virtualization (or PYITE_NO_NESTED=1)
#   ./vm/up.sh --only-areas    # an existing VM: ask only which areas (question 4); size, versions, VS Code unchanged
#   ./vm/up.sh --videos linux,automation   # after the install, download these areas' lesson videos for offline
#                              #   use (all, or none); in a terminal, without it, question 5 asks, showing each size
# Guest-VM lab nodes (ADR-0019) boot with KVM when the VM has nested virtualization, which Lima gives on Apple M3
# or later with macOS 15 or later. up.sh turns it on there, for a new VM and, with one restart, for an existing
# one (the summary says so first); elsewhere, or with --no-nested, their labs boot in software emulation.
# It asks nothing when stdin isn't a terminal, or when flags gave every answer; then a flag's answer
# counts, a missing size takes the default, SR Linux stays as it is, and VS Code is skipped unless
# --vscode or --yes. Sizes are in docs/MACHINE_SIZES.md. A size that would leave the host less than a
# quarter of its memory is refused.
set -euo pipefail

NAME="${PYITE_VM:-pyite}"
HOST_OS="${PYITE_HOST_OS:-$(uname -s)}"   # PYITE_HOST_OS: tests
REPO="$(cd "$(dirname "$0")/.." && pwd)"
AREAS="${PYITE_AREAS:-}" ADD_AREAS="" DROP_AREAS=""
SIZE="${PYITE_SIZE:-}" SRL="" VSC="" YES="" DRY="" ONLY_AREAS="" VIDEOS="${PYITE_VIDEOS:-}" NO_NESTED="${PYITE_NO_NESTED:-}" VMGUEST="${PYITE_VMGUEST:-1}" VMG_SET=""
[[ "${PYITE_VMGUEST:-}" == 0 ]] && VMG_SET=off
[[ -n "${PYITE_NO_SRLINUX:-}" ]] && SRL=off
while [[ $# -gt 0 ]]; do
  case "$1" in
    --size) SIZE="${2:-}"; shift ;;
    --size=*) SIZE="${1#--size=}" ;;
    --no-srlinux) SRL=off ;;
    --with-srlinux) SRL=on ;;
    --vscode) VSC=yes ;;
    --no-vscode) VSC=no ;;
    -y|--yes) YES=1 ;;
    --dry-run) DRY=1 ;;
    --no-nested) NO_NESTED=1 ;;
    --vmguest) VMGUEST=1 VMG_SET=on ;;
    --no-vmguest) VMGUEST=0 VMG_SET=off ;;
    --areas) AREAS="${2:-}"; shift ;;
    --areas=*) AREAS="${1#--areas=}" ;;
    --add-areas) ADD_AREAS="${2:-}"; shift ;;
    --add-areas=*) ADD_AREAS="${1#--add-areas=}" ;;
    --drop-areas) DROP_AREAS="${2:-}"; shift ;;
    --drop-areas=*) DROP_AREAS="${1#--drop-areas=}" ;;
    --only-areas) ONLY_AREAS=1 ;;
    --videos) VIDEOS="${2:-}"; shift ;;
    --videos=*) VIDEOS="${1#--videos=}" ;;
    -h|--help) sed -n '2,29p' "$0"; exit 0 ;;
    *) echo "unknown option: $1 (use --size S|M|L|XL|XXL, --areas LIST, --add-areas LIST, --drop-areas LIST, --no-srlinux, --with-srlinux, --vscode, --no-vscode, --yes, --dry-run, --vmguest, --no-vmguest, --no-nested, --only-areas, --videos LIST)"; exit 2 ;;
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
too_big() { (( $(size_field "$1" 2) * 4 > HOST_GB * 3 )); }

if [[ -n "$SIZE" ]]; then
  [[ -n "$(size_field "$SIZE" 2)" ]] || { echo "unknown size '$SIZE': use S, M, L, XL or XXL"; exit 2; }
  if too_big "$SIZE"; then
    echo "Size $SIZE gives the VM $(size_field "$SIZE" 2) GB, and this machine has ${HOST_GB} GB:"
    echo "that leaves too little for the host. The largest size it takes is ${MAXOK:-none}${SUGGEST:+ (suggested: $SUGGEST)}."
    exit 1
  fi
fi
# the size a new VM gets when none is asked for: M, or S on a machine that can't spare M
DEFAULT_SIZE=M
[[ -z "$SUGGEST" || "$SUGGEST" == S ]] && DEFAULT_SIZE=S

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

# Nested virtualization (KVM inside the VM, for guest-VM lab nodes, ADR-0019): Lima's vz driver has it on Apple M3 or
# later with macOS 15 or later (Lima 1.1 or later), and refuses the setting elsewhere. On Linux hosts there is
# nothing to set: an x86_64 KVM host with nested on already gives the VM /dev/kvm; elsewhere guests use TCG.
# PYITE_CPU_BRAND, PYITE_MACOS_VERSION, PYITE_LIMA_VERSION: tests (pretend to be another Mac).
nested_ok() {
  [[ "$VMGUEST" != 0 && -z "$NO_NESTED" && "$HOST_OS" == Darwin ]] || return 1
  local brand ver lima n
  brand="${PYITE_CPU_BRAND:-$(sysctl -n machdep.cpu.brand_string 2>/dev/null || true)}"
  ver="${PYITE_MACOS_VERSION:-$(sw_vers -productVersion 2>/dev/null || echo 0)}"
  lima="${PYITE_LIMA_VERSION:-$(limactl --version 2>/dev/null | awk '{print $NF}')}"
  [[ "$brand" =~ ^Apple\ M([0-9]+) ]] || return 1
  n="${BASH_REMATCH[1]}"
  (( n >= 3 )) || return 1
  (( ${ver%%.*} >= 15 )) || return 1
  lima="${lima#v}"
  [[ "$lima" =~ ^([0-9]+)\.([0-9]+) ]] || return 1
  (( BASH_REMATCH[1] > 1 || (BASH_REMATCH[1] == 1 && BASH_REMATCH[2] >= 1) ))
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


# ------------------------------------------------------------------ what is there now
# VS Code's `code` command: on PATH, or inside the app on a Mac. PYITE_CODE: tests (a stand-in, or "none").
CODE="${PYITE_CODE-}"
if [[ -z "$CODE" ]]; then
  CODE="$(command -v code || true)"
  for c in "/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code" \
           "$HOME/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code"; do
    [[ -z "$CODE" && -x "$c" ]] && CODE="$c"
  done
fi
[[ "$CODE" == none ]] && CODE=""

EXISTS="" CUR_SIZE="" CUR_DESC="" CUR_SRL="" STATUS=""
if command -v limactl >/dev/null && limactl list -q 2>/dev/null | grep -qx "$NAME"; then
  EXISTS=1
  read -r cur_cpus cur_mem < <(limactl list "$NAME" --format '{{.CPUs}} {{.Memory}}' </dev/null)
  for s in $SIZES; do [[ "$(echo "$s" | cut -d: -f2)" == $(( cur_mem / 1073741824 )) ]] && CUR_SIZE="${s%%:*}"; done
  CUR_DESC="$(( cur_mem / 1073741824 )) GB, ${cur_cpus} CPUs"
  STATUS="$(limactl list "$NAME" --format '{{.Status}}' 2>/dev/null || true)"
fi

# NESTED_ON: this VM has nested virtualization; NESTED_TODO: up.sh turns it on now (an existing VM: a restart)
NESTED_ON="" NESTED_TODO=""
if [[ -n "$EXISTS" ]] && limactl list "$NAME" --format '{{json .Config.NestedVirtualization}}' 2>/dev/null | grep -qx true; then
  NESTED_ON=1
fi
[[ -z "$NESTED_ON" ]] && nested_ok && NESTED_TODO=1

# --only-areas (pyite areas): question 4 alone, on an existing VM; nothing else changes
if [[ -n "$ONLY_AREAS" ]]; then
  [[ -n "$EXISTS" ]] || { echo "There is no PYITE VM (${NAME}) yet: set it up first (./vm/up.sh, or pyite up)."; exit 1; }
  { [[ -t 0 ]] || [[ -n "${PYITE_ASSUME_TTY:-}" ]]; } || [[ -n "$AREAS" ]] || \
    { echo "--only-areas asks in a terminal; elsewhere give the areas: --areas LIST, --add-areas or --drop-areas"; exit 2; }
  VSC=no
fi
ASK=""
# --add-areas / --drop-areas on their own change only the image sets: no questions
if [[ -z "$YES" && -z "$ADD_AREAS$DROP_AREAS" ]] && { [[ -t 0 ]] || [[ -n "${PYITE_ASSUME_TTY:-}" ]]; } \
   && { [[ -z "$SIZE" ]] || [[ -z "$SRL" ]] || [[ -z "$VSC" && -n "$CODE" ]] || [[ -z "$AREAS" ]]; }; then
  ASK=1
fi

# SR Linux in the existing VM (on/off, from /etc/pyite/settings.yaml), when a question needs it
CUR_ON=""; CUR_OFF=""   # the image sets the existing VM leaves out (its settings' sets_off, and kinds_off vm), space-separated
if [[ -n "$ASK" && ( -z "$SRL" || -z "$AREAS" ) && -n "$EXISTS" ]]; then
  if [[ "$STATUS" != Running && -z "$DRY" ]]; then
    echo "Starting ${NAME} to read its current settings."
    limactl start "$NAME" </dev/null >/dev/null 2>&1 || true
  fi
  if settings="$(limactl shell "$NAME" cat /etc/pyite/settings.yaml </dev/null 2>/dev/null)"; then
    if grep -qE '^- srl *$|^kinds_off:.*[[ ,]srl[],]' <<<"$settings"; then CUR_SRL=off; else CUR_SRL=on; fi
    CUR_OFF="$(awk '/^[a-z_]+:/ {k=$1} /^- / && k=="sets_off:" {printf "%s ", $2} /^- vm *$/ && k=="kinds_off:" {printf "vmguest "}' <<<"$settings")"
    CUR_ON="$(awk '/^[a-z_]+:/ {k=$1} /^- / && k=="sets_on:" {printf "%s ", $2}' <<<"$settings")"
  fi
fi
# images.yaml sets: (Gitea #1487) as "name|title|size|required|default-off" lines, read with awk (a Mac's python3
# has no PyYAML). A default-off set (OpenSearch) is left out unless asked for: Enter doesn't add it.
SETS="$(awk '/^sets:/ {f=1; next} f && /^[^ #]/ {exit}
  f && /^  [a-z-]+:/ {if (n) print n "|" t "|" z "|" r "|" d; n=$1; sub(":", "", n); t=""; z=""; r=""; d=""}
  f && /^    title:/ {t=$0; sub(/^    title: */, "", t)} f && /^    size:/ {z=$2} f && /^    required: *true/ {r=1}
  f && /^    default: *off/ {d=1}
  END {if (n) print n "|" t "|" z "|" r "|" d}' "$REPO/images.yaml")"
DEFAULT_OFF="$(awk -F'|' '$5 == 1 {printf "%s ", $1}' <<<"$SETS")"
for d in $DEFAULT_OFF; do [[ " ${CUR_ON:-} " == *" $d "* || " ${CUR_OFF:-} " == *" $d "* ]] || CUR_OFF+="$d "; done
OFF_NOTE=""   # "opensearch (3.4 GB, add with --areas/--add-areas opensearch)"
while IFS='|' read -r n t z r d; do
  [[ "$d" == 1 ]] && OFF_NOTE+="${OFF_NOTE:+, }$n ($z GB, add with --areas/--add-areas $n)"
done <<<"$SETS"
SRL_IMAGE="$(awk '/^  srl:/ {f=1} f && /^    image:/ {print $2; exit}' "$REPO/images.yaml")"

# ------------------------------------------------------------------ the questions
SIZE_TEXT="" SRL_TEXT="" CHANGED_SIZE=""
prompt() { local a=""; printf '%s' "$1" >&2; read -r a || true; printf '%s' "$a"; }

if [[ -n "$ASK" ]]; then
  echo
  echo "PYITE setup"
  echo
  if [[ -z "$SIZE" && -z "$ONLY_AREAS" ]]; then
    allowed="" line=""
    for s in $SIZES; do
      n="${s%%:*}"
      too_big "$n" && [[ -n "$allowed" ]] && break
      allowed+=" $n"; line+="${n} ($(size_field "$n" 2) GB)  "
    done
    def="${CUR_SIZE:-$DEFAULT_SIZE}"
    if [[ -n "$EXISTS" ]]; then
      echo "1. Machine size  [detected: ${HOST_GB} GB, ${HOST_CPUS} CPUs; ${NAME} now: ${CUR_SIZE:-not a PYITE size} (${CUR_DESC})]"
      [[ -z "$CUR_SIZE" ]] && def="keep"
      echo "     A new size restarts the VM: running labs stop; labs and progress are kept."
    else
      echo "1. Machine size  [detected: ${HOST_GB} GB, ${HOST_CPUS} CPUs]"
    fi
    while :; do
      a="$(prompt "     ${line}  (Enter = ${def}): " | tr '[:lower:]' '[:upper:]' | tr -d ' ')"
      a="${a:-$def}"
      [[ "$a" == KEEP ]] && a=keep
      if [[ "$a" == keep || " $allowed " == *" $a "* ]]; then break; fi
      echo "     Type one of:${allowed}"
    done
    if [[ -n "$EXISTS" && ( "$a" == keep || "$a" == "$CUR_SIZE" ) ]]; then
      SIZE_TEXT="size ${CUR_SIZE:-as it is} (no change)"
    else
      SIZE="$a"
      [[ -n "$EXISTS" ]] && CHANGED_SIZE=1
    fi
    echo
  fi
  if [[ -z "$SRL" && -z "$ONLY_AREAS" ]]; then
    def=1; [[ "$CUR_SRL" == off ]] && def=2
    echo "2. Lab versions${CUR_SRL:+  [${NAME} now: $([[ $CUR_SRL == off ]] && echo FRR only || echo Mixed)]}"
    echo "     1) Mixed: FRR + Nokia SR Linux   (downloads about 0.7 GB, 2.3 GB on disk)"
    echo "     2) FRR only: smaller. Labs run in their FRR versions; the one lab without one is hidden"
    while :; do
      a="$(prompt "   Choose [${def}]: " | tr -d ' ')"; a="${a:-$def}"
      [[ "$a" == 1 || "$a" == 2 ]] && break
      echo "     Type 1 or 2"
    done
    want=on; [[ "$a" == 2 ]] && want=off
    [[ "$want" != "$CUR_SRL" ]] && SRL="$want"   # the same as now: leave the settings alone
    [[ "$want" == off ]] && SRL_TEXT="FRR only" || SRL_TEXT="Mixed"
    echo
  fi
  if [[ -z "$VSC" ]]; then
    echo "3. VS Code extension"
    if [[ -n "$CODE" ]]; then
      if "$CODE" --list-extensions </dev/null 2>/dev/null | grep -qix 'pyite.pyite'; then
        q="   VS Code found, with the PYITE extension. Update it from this copy of PYITE? [Y/n] "
      else
        q="   VS Code found. Install the PYITE extension? [Y/n] "
      fi
      a="$(prompt "$q")"
      [[ -z "$a" || "$a" == [Yy]* ]] && VSC=yes || VSC=no
    else
      echo "   VS Code not found: skipped. To add the extension later, install VS Code"
      echo "   (https://code.visualstudio.com), then run: ./vm/up.sh --vscode"
      VSC=no
    fi
    echo
  fi
  if [[ -z "$AREAS" && -n "$SETS" ]]; then
    # 4. image sets (Gitea #1487). SR Linux is question 2, so it isn't listed here; Enter keeps what there is
    # (a new VM: everything). The answer becomes --areas, with srlinux added when the lab versions are Mixed.
    opt=()
    echo "4. Areas: which lab images to install${EXISTS:+${CUR_OFF:+  [${NAME} now leaves out: ${CUR_OFF% }]}}"
    i=0
    while IFS='|' read -r n t z r d; do
      [[ "$n" == srlinux ]] && continue
      if [[ -n "$r" ]]; then printf '         %-14s %4s GB  %s (always)\n' "$n" "$z" "$t"; continue; fi
      i=$((i + 1)); opt+=("$n")
      mark=" "; [[ " $CUR_OFF " == *" $n "* ]] || mark="*"
      printf '   %s %2d) %-14s %4s GB  %s\n' "$mark" "$i" "$n" "$z" "$t"
    done <<<"$SETS"
    [[ -n "$EXISTS" ]] && keep="keep the ones marked *" || keep="everything${OFF_NOTE:+ except $OFF_NOTE}"
    while :; do
      a="$(prompt "   Numbers to install, e.g. 1,3 (all = everything; Enter = ${keep}): " | tr -d ' ')"
      [[ -z "$a" ]] && break
      [[ "$a" == all ]] && { AREAS=all; break; }
      pick="" ok=1
      for x in ${a//,/ }; do
        if [[ "$x" =~ ^[0-9]+$ ]] && (( x >= 1 && x <= ${#opt[@]} )); then pick+="${pick:+,}${opt[$((x - 1))]}"; else ok=""; fi
      done
      [[ -n "$ok" ]] && { AREAS="${pick:-networking}"; AREAS_ASKED=1; break; }
      echo "     Type numbers from 1 to ${#opt[@]}, separated by commas, or all"
    done
    echo
  fi
fi
[[ -z "$VSC" && -n "$YES" && -n "$CODE" ]] && VSC=yes
[[ -z "$VSC" ]] && VSC=no

# ------------------------------------------------------------------ the plan
pick="${SIZE:-$DEFAULT_SIZE}"
# PYITE_MEMORY / PYITE_CPUS still set raw numbers, for a VM outside the size table
MEMORY="${PYITE_MEMORY:-$(size_field "$pick" 2)}"
CPUS="${PYITE_CPUS:-$(size_field "$pick" 3)}"
# never more CPUs than three quarters of the host's
(( CPUS * 4 > HOST_CPUS * 3 )) && CPUS=$(( HOST_CPUS * 3 / 4 > 2 ? HOST_CPUS * 3 / 4 : 2 ))
USER_SIZE="$SIZE"   # asked for (flag or answer), not the default
[[ -z "$EXISTS" && -z "${PYITE_MEMORY:-}${PYITE_CPUS:-}" ]] && SIZE="$pick"

if [[ -z "$SIZE_TEXT" ]]; then
  if [[ -n "$EXISTS" && -n "$SIZE" ]]; then SIZE_TEXT="size ${SIZE}${CUR_SIZE:+ (was ${CUR_SIZE})}"
  elif [[ -n "$EXISTS" ]]; then SIZE_TEXT="size ${CUR_SIZE:-as it is} (no change)"
  else SIZE_TEXT="size ${pick}"; fi
fi
if [[ -z "$SRL_TEXT" ]]; then
  case "$SRL" in
    off) SRL_TEXT="FRR only" ;;
    on) SRL_TEXT="Mixed" ;;
    *) [[ -n "$EXISTS" ]] && SRL_TEXT="lab versions as they are" || SRL_TEXT="Mixed" ;;
  esac
fi
[[ "$VSC" == yes ]] && VSC_TEXT="VS Code extension" || VSC_TEXT="no VS Code extension"

INSTALL_ARGS=()
[[ "$SRL" == off ]] && INSTALL_ARGS+=(--no-srlinux)
[[ "$SRL" == on ]] && INSTALL_ARGS+=(--with-srlinux)
[[ -n "$SIZE" ]] && INSTALL_ARGS+=(--size "$SIZE")
# guest-VM nodes: only an explicit flag changes the install's choice (kept in /etc/pyite/settings.yaml)
[[ "$VMG_SET" == off ]] && INSTALL_ARGS+=(--no-vmguest)
[[ "$VMG_SET" == on ]] && INSTALL_ARGS+=(--with-vmguest)
# image sets (Gitea #1487): only when asked; a plain re-run keeps the install's choice. Areas picked at question 4
# leave SR Linux as question 2 has it (Mixed adds srlinux; FRR only, the --no-srlinux above, leaves it out).
if [[ -n "${AREAS_ASKED:-}" ]]; then
  srl_now="${SRL:-${CUR_SRL:-on}}"
  [[ "$srl_now" == on ]] && AREAS+=",srlinux"
fi
[[ -n "$AREAS" ]] && INSTALL_ARGS+=(--areas "$AREAS")
[[ -n "$ADD_AREAS" ]] && INSTALL_ARGS+=(--add-areas "$ADD_AREAS")
[[ -n "$DROP_AREAS" ]] && INSTALL_ARGS+=(--drop-areas "$DROP_AREAS")
# what the web UI and labctl name as the way back to Mixed on an FRR-only install
RERUN="cd \"${REPO}\" && ./vm/up.sh"

if [[ -n "$ASK" ]]; then
  echo "Summary: ${SIZE_TEXT}, ${SRL_TEXT}, ${VSC_TEXT}, areas: ${AREAS:-$([[ -n "$EXISTS" ]] && echo "as they are" || echo all)}"
  [[ -n "$CHANGED_SIZE" ]] && echo "  (the new size restarts ${NAME}: running labs stop)"
  [[ -n "$NESTED_TODO" && -n "$EXISTS" ]] && echo "  (turns on guest VMs with KVM, nested virtualization: restarts ${NAME}, running labs stop; --no-nested skips it)"
  a="$(prompt "Continue? [Y/n] ")"
  if [[ -n "$a" && "$a" != [Yy]* ]]; then echo "Nothing changed."; exit 0; fi
fi

if [[ -n "$DRY" ]]; then
  echo
  echo "Dry run: nothing changed. Without --dry-run, up.sh would:"
  if [[ -z "$EXISTS" ]]; then
    echo "  create ${NAME}: size ${pick} (${MEMORY} GB, ${CPUS} CPUs)"
  elif [[ -n "$SIZE" ]]; then
    echo "  start ${NAME}, resized to ${SIZE} (${MEMORY} GB, ${CPUS} CPUs) if it isn't already"
  else
    echo "  start ${NAME} (no resize)"
  fi
  if [[ -n "$NESTED_TODO" && -n "$EXISTS" ]]; then
    echo "  turn on nested virtualization in ${NAME} (guest VMs with KVM): restart it, running labs stop"
  elif [[ -n "$NESTED_TODO" ]]; then
    echo "  with nested virtualization (guest VMs with KVM)"
  fi
  echo "  run in ${NAME}: sudo bash /pyite/scripts/install.sh${INSTALL_ARGS[*]:+ ${INSTALL_ARGS[*]}}"
  [[ -n "$VIDEOS" && "$VIDEOS" != none ]] && echo "  download the lesson videos of: ${VIDEOS} (labctl videos get)"
  if [[ "$VSC" == yes && -n "$CODE" ]]; then
    echo "  build vscode/pyite.vsix (npm ci, compile, package) and install it: code --install-extension"
  elif [[ "$VSC" == yes ]]; then
    echo "  skip the VS Code extension: VS Code not found"
  fi
  exit 0
fi

# The VM did not start with nested virtualization on: take the setting out again and start it without (guest VMs
# then boot in software emulation, a minute or two).
nested_fallback() {
  echo "${NAME} did not start with nested virtualization; starting it without. Guest-VM labs boot in software (a minute or two)."
  limactl stop "$NAME" >/dev/null 2>&1 || true
  limactl edit "$NAME" --tty=false --start=false --set 'del(.nestedVirtualization)'
  limactl start "$NAME" >/dev/null 2>&1 || { echo "${NAME} did not start: limactl start ${NAME} shows why."; exit 1; }
}

# VS Code: build the extension from this copy of PYITE (vscode/) and install it. Install time only:
# npm downloads the build tools now; the extension itself needs nothing from the internet later.
vscode_install() {
  local missing=() major vsix="${REPO}/vscode/pyite.vsix"
  if [[ -z "$CODE" ]]; then
    echo "VS Code not found, so the PYITE extension was not installed. Install VS Code"
    echo "(https://code.visualstudio.com), then run: ./vm/up.sh --vscode"
    return 0
  fi
  command -v node >/dev/null || missing+=("Node.js")
  command -v npm >/dev/null || missing+=("npm")
  if (( ${#missing[@]} == 0 )); then
    major="$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0)"
    (( major >= 20 )) || missing+=("Node.js 20 or newer (this one is $(node --version 2>/dev/null))")
  fi
  if (( ${#missing[@]} )); then
    echo "The PYITE extension for VS Code was not installed: building it needs ${missing[*]}."
    echo "Install Node.js 20 or newer (it comes with npm: brew install node, or https://nodejs.org),"
    echo "then run: ./vm/up.sh --vscode"
    return 0
  fi
  echo "Building the PYITE extension for VS Code (vscode/pyite.vsix)."
  if ! (cd "${REPO}/vscode" && npm ci --no-audit --no-fund --loglevel=error >/dev/null \
        && npm run -s compile && npm run -s package >/dev/null); then
    echo "Building the extension failed (see above); the VM is ready without it. Try again: ./vm/up.sh --vscode"
    return 0
  fi
  if "$CODE" --install-extension "$vsix" --force >/dev/null; then
    echo "Installed the PYITE extension in VS Code: open the PYITE view (its icon in the activity bar)."
  else
    echo "VS Code didn't install ${vsix} (see above). Install it from VS Code: Extensions, ..., Install from VSIX."
  fi
}

# 5. Lesson videos for offline use (they stream without it): asked once the VM is ready, since the list by area
# comes from labctl in the VM, with each area's size. --videos LIST|all|none answers it; --yes or no terminal: none.
# Nothing is asked while videos.yaml lists no videos.
videos_step() {
  local tsv list="" a i n id title count bytes here opt=() x
  [[ "$VIDEOS" == none ]] && return 0
  [[ -n "$VIDEOS" || ( -n "$ASK" && -z "$ONLY_AREAS" ) ]] || return 0
  tsv="$(limactl shell "$NAME" labctl videos list --tsv </dev/null 2>/dev/null)" || return 0
  [[ -n "$tsv" ]] || return 0
  if [[ -n "$VIDEOS" ]]; then
    list="${VIDEOS//,/ }"
  else
    echo
    echo "5. Lesson videos: download them for offline use? (Without a download they stream from the internet.)"
    i=0
    while IFS=$'\t' read -r id title count bytes here; do
      i=$((i + 1)); opt+=("$id")
      printf '   %2d) %-14s %7s  %s lessons, %s%s\n' "$i" "$id" "$(awk -v b="$bytes" 'BEGIN {printf (b >= 1e8 ? "%.1f GB" : "%.0f MB"), (b >= 1e8 ? b / 1e9 : b / 1e6)}')" \
        "$count" "$title" "$([[ "$here" == "$bytes" ]] && echo ' (downloaded)')"
    done <<<"$tsv"
    while :; do
      a="$(prompt "   Numbers to download, e.g. 1,3 (all = every area; Enter = none; later: pyite videos): " | tr -d ' ')"
      [[ -z "$a" ]] && return 0
      [[ "$a" == all ]] && { list=all; break; }
      list="" n=1
      for x in ${a//,/ }; do
        if [[ "$x" =~ ^[0-9]+$ ]] && (( x >= 1 && x <= ${#opt[@]} )); then list+=" ${opt[$((x - 1))]}"; else n=""; fi
      done
      [[ -n "$n" && -n "$list" ]] && break
      echo "     Type numbers from 1 to ${#opt[@]}, separated by commas, or all"
    done
  fi
  echo
  # shellcheck disable=SC2086
  limactl shell "$NAME" labctl videos get $list </dev/null || echo "Some videos did not download; try again later: pyite videos"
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

if [[ -n "$EXISTS" ]]; then
  if [[ -n "$SIZE" ]]; then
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
  # guest-VM lab nodes boot with KVM once the VM has nested virtualization (ADR-0019): turn it on (the VM restarts)
  if [[ -n "$NESTED_TODO" ]]; then
    echo "Turning on guest VMs (nested virtualization) in ${NAME}: the VM restarts and running labs stop."
    limactl stop "$NAME" >/dev/null 2>&1 || true
    limactl edit "$NAME" --tty=false --start=false --set '.nestedVirtualization = true'
  fi
  if ! limactl start "$NAME" >/dev/null 2>&1 && [[ -n "$NESTED_TODO" ]]; then
    nested_fallback
  fi
else
  echo "Creating ${NAME}: size ${pick} (${MEMORY} GB, ${CPUS} CPUs)."
  [[ -z "$USER_SIZE" && -n "$SUGGEST" && "$SUGGEST" != "$pick" ]] && \
    echo "  This machine (${HOST_GB} GB) could take size ${SUGGEST}: ./vm/up.sh --size ${SUGGEST} (docs/MACHINE_SIZES.md)."
  NESTED_SET=""
  [[ -n "$NESTED_TODO" ]] && NESTED_SET=' | .nestedVirtualization=true'
  if ! limactl start --name "$NAME" --tty=false \
    --set ".cpus=${CPUS} | .memory=\"${MEMORY}GiB\" | .mounts=$(mounts_json)${VM_TYPE_SET:-}${NESTED_SET}" \
    "${REPO}/vm/pyite.yaml"; then
    [[ -n "$NESTED_TODO" ]] || exit 1
    nested_fallback
  fi
fi

# Lab versions and size are recorded in the VM (/etc/pyite/settings.yaml); PYITE_RERUN is the command the
# web UI names for putting SR Linux back on an FRR-only install.
limactl shell "$NAME" sudo env "PYITE_RERUN=${RERUN}" bash /pyite/scripts/install.sh ${INSTALL_ARGS[@]+"${INSTALL_ARGS[@]}"}

if [[ "$SRL" == off && "$CUR_SRL" == on && -n "$SRL_IMAGE" ]]; then
  echo
  echo "FRR only: the SR Linux image stays in ${NAME} (2.3 GB on disk). To free that space:"
  echo "  limactl shell ${NAME} docker image rm ${SRL_IMAGE}"
fi
[[ "$VSC" == yes ]] && { echo; vscode_install; }
videos_step

cat <<EOF

PYITE VM is ready.
  Shell into it:      limactl shell ${NAME}
  List labs:          limactl shell ${NAME} labctl list
  Web UI:             http://localhost:8080 (service pyite-ui, starts with the VM)
EOF
