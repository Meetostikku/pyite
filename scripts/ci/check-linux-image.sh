#!/usr/bin/env bash
# Boot two pyite/linux containers the way containerlab starts lab nodes (privileged, systemd as process 1) and check
# that the image behaves as one machine per node on a shared kernel:
#   - it leaves the VM's own kernel settings alone (Gitea #835): only net.* settings are per network namespace, so a
#     kernel.*, vm.* or fs.* key that systemd-sysctl applies at boot would change the whole VM;
#   - every node gets its own machine ID (#839) and, when it starts ssh, its own SSH host keys (#838), and the
#     image itself ships neither;
#   - a user other than root logs in over SSH, and the VM's AppArmor logs no denial for it (#867): unix_chkpwd, the
#     helper that reads /etc/shadow for pam_unix, runs under the VM's AppArmor profile of that name, which needs
#     scripts/install.sh's local include on a Red Hat family image (its /etc/shadow is mode 0000);
#   - a node's AppArmor namespace (pyite-apparmor, 32-linux-security) holds its profiles and goes when it stops, and
#     no pyite-* namespace is left in the VM by a node that is gone;
#   - it lists, as notes, the image's programs that one of the VM's AppArmor profiles confines (#837): the kernel
#     attaches a profile by the program's path, so a program in a lab node can be confined by the VM's profile.
# Usage (inside the VM, as root): scripts/ci/check-linux-image.sh [image]   (default pyite/linux:latest)
# The SSH login uses a client from $CLIENT_IMAGE (default pyite/linux:latest) in the node's network namespace.
# Prints one line per check and exits non-zero if any fails.
set -euo pipefail
if [ "$(id -u)" != 0 ]; then
  echo "check-linux-image.sh: run it as root (sudo -n $0 ...): it reads the kernel's AppArmor policy and boots privileged containers" >&2
  exit 2
fi
img=${1:-pyite/linux:latest}
keys=(kernel.core_pattern kernel.pid_max)
before=$(sysctl -n "${keys[@]}")
a=pyite-image-check-$$-a b=pyite-image-check-$$-b
fail=0
pass() { echo "PASS $*"; }
bad() { echo "FAIL $*"; fail=1; }
inside() { docker exec "$1" bash -c "$2"; }

# what the image itself ships, before any boot
shipped=$(docker run --rm --entrypoint sh "$img" -c 'cat /etc/machine-id; ls /etc/ssh/ssh_host_* 2>/dev/null' || true)
if [ -z "$shipped" ]; then pass "the image ships an empty machine ID and no SSH host keys"
else bad "the image ships a machine ID or SSH host keys:"; while IFS= read -r l; do echo "    $l"; done <<< "$shipped"; fi

for n in "$a" "$b"; do docker run -d --rm --privileged --cgroupns=private --name "$n" "$img" >/dev/null; done
trap 'docker rm -f "$a" "$b" >/dev/null 2>&1 || true' EXIT
for n in "$a" "$b"; do
  state=
  for _ in $(seq 60); do
    state=$(inside "$n" 'systemctl is-system-running' 2>/dev/null || true)
    case $state in running|degraded) break ;; esac
    sleep 1
  done
  echo "booted ${n##*-}: systemctl is-system-running says '$state'"
done

# sysctl (#835): systemd-sysctl.service is the boot step that applies sysctl.d. A Red Hat family image may not have
# it (AlmaLinux ships it in systemd-udev) or may mask it (#874): then nothing applies sysctl.d at boot (#875).
load=$(inside "$a" 'systemctl show -p LoadState --value systemd-sysctl.service')
case $load in
  masked|not-found) pass "systemd-sysctl.service is $load, so the image applies no sysctl.d settings at boot" ;;
  *)
    ran=$(inside "$a" 'systemctl show -p ActiveState --value systemd-sysctl.service')
    if [ "$ran" = active ]; then pass "systemd-sysctl.service ran at boot"; else bad "systemd-sysctl.service is '$ran', so the next check proves nothing"; fi
    # every setting it applies must be a per-namespace net.* key (sysctl.d(5) syntax: "key = value", "-key = value")
    # shellcheck disable=SC2016  # $b expands in the node's shell, not here
    global=$(inside "$a" 'for b in /usr/lib/systemd/systemd-sysctl /lib/systemd/systemd-sysctl; do [ -x "$b" ] && exec "$b" --cat-config; done; echo "no systemd-sysctl binary"' \
      | grep -Ev '^[[:space:]]*([#;]|$)' | grep -Ev '^[[:space:]]*-?net[.]' || true)
    if [ -z "$global" ]; then pass "the image applies only net.* settings at boot"
    else bad "the image applies settings outside net.* at boot:"; while IFS= read -r l; do echo "    $l"; done <<< "$global"; fi ;;
esac

# machine ID (#839): 32 hexadecimal digits (machine-id(5)), different on each node
ida=$(inside "$a" 'cat /etc/machine-id') idb=$(inside "$b" 'cat /etc/machine-id')
if [[ $ida =~ ^[0-9a-f]{32}$ && $idb =~ ^[0-9a-f]{32}$ && $ida != "$idb" ]]; then pass "each node has its own machine ID"
else bad "machine IDs: '$ida' and '$idb'"; fi

# SSH host keys (#838), when the image has an SSH server: start it as a lab would, then compare the fingerprints
if inside "$a" 'test -x /usr/sbin/sshd'; then
  # the unit is ssh.service on Debian and sshd.service on the Red Hat family (#875)
  unit=ssh; inside "$a" 'test -e /usr/lib/systemd/system/sshd.service' && unit=sshd
  fp() { inside "$1" "systemctl start $unit && systemctl is-active -q $unit && ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub" | cut -d' ' -f2; }
  fa=$(fp "$a" || true) fb=$(fp "$b" || true)
  if [[ $fa == SHA256:* && $fb == SHA256:* && $fa != "$fb" ]]; then pass "ssh starts, with host keys of each node's own"
  else bad "ssh host key fingerprints: '$fa' and '$fb'"; fi
else
  echo "skip: no SSH server in the image"
fi

# Non-root login (#867): sshd's account phase runs unix_chkpwd for a user other than root. A key login from a
# client in the node's network namespace must work, and the VM's kernel log must gain no AppArmor denial for it.
# The login is the test: AppArmor logs a capability denial once and leaves out repeats of it, so a VM that has
# already logged one can refuse the login and add no line; the denial count only adds a second witness.
if inside "$a" 'test -x /usr/sbin/sshd'; then
  client=${CLIENT_IMAGE:-pyite/linux:latest}
  unit=ssh; inside "$a" 'test -e /usr/lib/systemd/system/sshd.service' && unit=sshd
  denials() { dmesg 2>/dev/null | grep -c 'apparmor="DENIED".*comm="unix_chkpwd"' || true; }
  kd=$(mktemp -d) && ssh-keygen -q -t ed25519 -N '' -f "$kd/id" >/dev/null
  inside "$a" "id pyitecheck >/dev/null 2>&1 || useradd -m pyitecheck; install -d -m 700 -o pyitecheck -g pyitecheck /home/pyitecheck/.ssh
    echo '$(cat "$kd/id.pub")' > /home/pyitecheck/.ssh/authorized_keys; chown pyitecheck: /home/pyitecheck/.ssh/authorized_keys
    chmod 600 /home/pyitecheck/.ssh/authorized_keys; systemctl start $unit" >/dev/null 2>&1 || true
  d0=$(denials)
  who=$(docker run --rm --network "container:$a" -v "$kd:/k:ro" --entrypoint ssh "$client" -i /k/id -o BatchMode=yes \
        -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null pyitecheck@127.0.0.1 id -un 2>&1 | grep -v '^Warning: Permanently added' || true)
  d1=$(denials)
  rm -r "$kd"
  if [ "$who" = pyitecheck ]; then pass "a user other than root logs in over SSH"
  else bad "a user other than root can't log in over SSH: $(tail -1 <<< "$who") (see scripts/host/apparmor-unix-chkpwd)"; fi
  if [ "$d1" = "$d0" ]; then pass "the VM's AppArmor logged no denial for unix_chkpwd during that login"
  else bad "the VM's AppArmor denied unix_chkpwd $((d1 - d0)) time(s) during that login"; fi
else
  echo "skip: no SSH server in the image"
fi

# AppArmor (#837), notes only: the image's programs that a VM profile in enforce mode attaches to by path
if [ -r /sys/kernel/security/apparmor/profiles ]; then
  enforced=$(sed -n 's/ (enforce)$//p' /sys/kernel/security/apparmor/profiles | sort -u)
  # a profile's attachment is the path after its name in /etc/apparmor.d ("profile NAME /path {" or "/path {")
  while read -r name path; do
    grep -qxF "$name" <<< "$enforced" || continue
    if inside "$a" "test -e '$path'"; then echo "note: $path in the image is confined by the VM's AppArmor profile '$name' (enforce)"; fi
  done < <(grep -hE '^[[:space:]]*(profile[[:space:]]+[^[:space:]]+[[:space:]]+)?/[^[:space:]{*]+[[:space:]]*(flags=[^{]*)?\{' /etc/apparmor.d/* 2>/dev/null \
    | sed -E 's/^[[:space:]]*//; s/^profile[[:space:]]+([^[:space:]]+)[[:space:]]+(\/[^[:space:]{]+).*/\1 \2/; s/^(\/[^[:space:]{]+).*/\1 \1/' | sort -u)
fi

# AppArmor policy namespaces (32-linux-security): pyite-apparmor.service gives a node a namespace of its own in the
# VM's kernel; profiles the node loads must land there, never in the VM's root namespace, and the namespace must go
# when the service stops and when the node shuts down
nsroot=/sys/kernel/security/apparmor/policy/namespaces
if inside "$a" 'test -x /usr/local/sbin/pyite-apparmor' && [ -d "$nsroot" ]; then
  rootcount=$(find /sys/kernel/security/apparmor/policy/profiles -mindepth 1 -maxdepth 1 | wc -l)
  inside "$a" 'systemctl start pyite-apparmor.service' >/dev/null
  ns=$(inside "$a" 'pyite-apparmor name')
  inside "$a" 'printf "%s\n" "profile pyite-check /usr/local/bin/pyite-check {" "}" > /tmp/pyite-check.profile && apparmor_parser -r /tmp/pyite-check.profile' >/dev/null 2>&1 || true
  if [ -d "$nsroot/$ns" ] && [ -n "$(find "$nsroot/$ns/profiles" -mindepth 1 -maxdepth 1 -name 'pyite-check.*')" ] && \
     [ "$(find /sys/kernel/security/apparmor/policy/profiles -mindepth 1 -maxdepth 1 | wc -l)" = "$rootcount" ]; then
    pass "a node's AppArmor profile loads into its own namespace $ns, not the VM's root namespace"
  else bad "pyite-apparmor: namespace '$ns' or its profile is missing, or the root namespace changed"; fi
  inside "$a" 'systemctl stop pyite-apparmor.service' >/dev/null
  if [ ! -d "$nsroot/$ns" ]; then pass "stopping pyite-apparmor.service removes the namespace"; else bad "namespace $ns is still in the VM after the service stopped"; fi
  inside "$b" 'systemctl start pyite-apparmor.service' >/dev/null
  nsb=$(inside "$b" 'pyite-apparmor name')
  docker stop -t 30 "$b" >/dev/null
  if [ ! -d "$nsroot/$nsb" ]; then pass "a node that shuts down removes its namespace"; else bad "namespace $nsb is still in the VM after its node stopped"; fi
else
  echo "skip: no pyite-apparmor in the image, or no AppArmor in this kernel"
fi
# what is left in the VM: a pyite-* namespace whose node is gone was not removed (a node killed, not stopped)
if [ -d "$nsroot" ]; then
  live=$(docker ps --format '{{.Names}}')
  for d in "$nsroot"/pyite-*; do
    [ -d "$d" ] || continue
    n=${d##*/}; n=${n#pyite-}
    if grep -qxF "$n" <<< "$live"; then echo "note: AppArmor namespace pyite-$n belongs to the running node $n"
    else bad "AppArmor namespace pyite-$n is left in the VM, and no node $n is running (remove it: echo -n ':pyite-$n:' > /sys/kernel/security/apparmor/.remove)"; fi
  done
fi

after=$(sysctl -n "${keys[@]}")
if [ "$before" = "$after" ]; then pass "the VM's ${keys[*]} are unchanged"
else bad "the VM's ${keys[*]} changed from [$(paste -sd' ' - <<< "$before")] to [$(paste -sd' ' - <<< "$after")]"; fi
exit $fail
