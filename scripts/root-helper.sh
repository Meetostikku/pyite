#!/usr/bin/env bash
# The root helper (ADR-0022): turn it on or off on this VM. scripts/install.sh runs this after writing the
# settings; it also runs alone:
#   sudo bash scripts/root-helper.sh            # as /etc/pyite/settings.yaml says (root_helper:)
#   sudo bash scripts/root-helper.sh on|off     # record the setting, then do it
# On: group pyite holds the folders the web UI writes and may use the helper's socket; user pyite-ui runs the web
# UI, with no Docker socket, no sudo and no capabilities. The learner joins the group, so labctl works without
# sudo. A systemd drop-in makes the UI unit pyite-ui's (it outlives vm/up.ps1, which writes the main unit on
# Windows). Off: everything on did is undone: the units, the drop-in, the folders' groups and modes as they were,
# and the group and user if this script made them. The helper's audit log (/var/log/pyite) is kept.
set -u
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SETTINGS="${SETTINGS:-/etc/pyite/settings.yaml}"
TARGET_USER="${TARGET_USER:-${SUDO_USER:-$(logname 2>/dev/null || echo root)}}"
STATE=/var/lib/pyite/root-helper   # what "on" changed, so "off" can put it back
DROPIN=/etc/systemd/system/pyite-ui.service.d/10-root-helper.conf
FOLDERS=("$REPO/.run" "$REPO/labs" "$REPO/packs")
LOCAL_RUN=/var/lib/pyite-run      # .run on the VM's own disk while the helper is on, where .run is shared over 9p
RUN_UNIT=pyite-run-local.service
log() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

[[ $EUID -eq 0 ]] || { echo "run with sudo"; exit 1; }
[[ -d /run/systemd/system ]] || { echo "root-helper.sh: no systemd here: nothing to do"; exit 0; }
if [[ -n "${1:-}" ]]; then
  python3 "$REPO/scripts/pyite-settings.py" "$SETTINGS" helper "$1" || exit 2
fi
WANT="$(python3 "$REPO/scripts/pyite-settings.py" "$SETTINGS" helper)"

# Each folder's files as they were (mode, group, path), once, before the first change; "off" restores them.
save_folders() {
  local i=0 d
  for d in "${FOLDERS[@]}"; do
    i=$((i + 1))
    [[ -e "$STATE/folder.$i" || ! -d "$d" ]] && continue
    printf '%s\n' "$d" > "$STATE/folder.$i.path"
    find "$d" -printf '%m %g %p\0' > "$STATE/folder.$i"
  done
}

share_with_group() {
  local d
  for d in "${FOLDERS[@]}"; do
    mkdir -p "$d"
    if ! chgrp -R pyite "$d" 2>/dev/null; then
      echo "warn: $d keeps the host's owners here, so group pyite couldn't be set: the web UI may not write it"
      continue
    fi
    chmod -R g+rwX "$d"
    find "$d" -type d -exec chmod g+s {} +   # new files and folders take the group too
  done
}

restore_folders() {
  local f d top mode grp path
  for f in "$STATE"/folder.[0-9]; do
    [[ -f "$f" ]] || continue
    d="$(cat "$f.path")"
    top="$(head -z -n1 "$f" | tr -d '\0')"
    grp="$(echo "$top" | cut -d' ' -f2)"
    # files made while it was on: the folder's own group, no setgid
    chgrp -R "$grp" "$d" 2>/dev/null
    find "$d" -type d -perm -2000 -exec chmod g-s {} + 2>/dev/null
    while IFS= read -r -d '' line; do
      mode="${line%% *}"; line="${line#* }"; grp="${line%% *}"; path="${line#* }"
      [[ -e "$path" && ! -L "$path" ]] || continue
      chgrp "$grp" "$path" 2>/dev/null; chmod "$mode" "$path" 2>/dev/null
    done < "$f"
    rm -f "$f" "$f.path"
  done
}

# A Linux host shares .run over 9p, which keeps the host's owner and refuses chgrp, so the web UI as pyite-ui
# couldn't write it (Gitea #2903). With the helper on, .run is copied onto the VM's own disk once and mounted over
# the shared folder; off copies it back and unmounts it. While it is on, the host checkout's .run doesn't change.
local_run_on() {
  [[ -f "/etc/systemd/system/$RUN_UNIT" ]] && return 0
  [[ "$(findmnt -no FSTYPE -T "$REPO/.run" 2>/dev/null | tail -n1)" == 9p ]] || return 0
  log "Lab state (.run/) onto the VM's own disk while the helper is on"
  rm -rf "$LOCAL_RUN" && mkdir -p "$LOCAL_RUN"
  cp -a "$REPO/.run/." "$LOCAL_RUN/" || { echo "error: could not copy $REPO/.run onto the VM's disk: nothing changed"; rm -rf "$LOCAL_RUN"; exit 1; }
  touch "$LOCAL_RUN/.pyite-from-host"
  cat > "/etc/systemd/system/$RUN_UNIT" <<UNIT
[Unit]
Description=PYITE lab state on the VM's own disk while the root helper is on (Gitea #2903)
RequiresMountsFor=$REPO/.run
Before=pyite-ui.service pyite-rootd.service

[Service]
Type=oneshot
RemainAfterExit=yes
# the shared .run first (Lima mounts it after boot), then this copy over it
ExecStartPre=/bin/sh -c 'for i in \$\$(seq 60); do [ "\$\$(findmnt -no FSTYPE -T $REPO/.run | tail -n1)" = 9p ] && exit 0; sleep 1; done; exit 1'
ExecStart=/bin/mount --bind $LOCAL_RUN $REPO/.run
ExecStop=/bin/umount $REPO/.run

[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload
  systemctl enable --now "$RUN_UNIT" >/dev/null 2>&1 || { echo "error: $REPO/.run could not be mounted ($RUN_UNIT)"; exit 1; }
}

local_run_off() {
  [[ -f "/etc/systemd/system/$RUN_UNIT" ]] || return 0
  log "Lab state (.run/) back to the shared folder"
  systemctl disable --now "$RUN_UNIT" >/dev/null 2>&1
  if mountpoint -q "$REPO/.run" && [[ "$(findmnt -no FSTYPE -T "$REPO/.run" | tail -n1)" != 9p ]]; then
    umount "$REPO/.run" 2>/dev/null || umount -l "$REPO/.run"   # a running lab's file kept it busy
  fi
  if [[ -e "$LOCAL_RUN/.pyite-from-host" && "$(findmnt -no FSTYPE -T "$REPO/.run" | tail -n1)" == 9p ]]; then
    if command -v rsync >/dev/null; then
      rsync -rlpt --delete --exclude /.pyite-from-host "$LOCAL_RUN/" "$REPO/.run/" \
        || { echo "error: .run could not be copied back: it stays in $LOCAL_RUN"; return 1; }
    else
      cp -r --preserve=mode,timestamps "$LOCAL_RUN/." "$REPO/.run/" \
        || { echo "error: .run could not be copied back: it stays in $LOCAL_RUN"; return 1; }
      rm -f "$REPO/.run/.pyite-from-host"
    fi
    rm -rf "$LOCAL_RUN"
  fi
  rm -f "/etc/systemd/system/$RUN_UNIT"
  systemctl daemon-reload
}

if [[ "$WANT" == on ]]; then
  log "Root helper (pyite-rootd) and the web UI as user pyite-ui"
  mkdir -p "$STATE" && chmod 700 "$STATE"
  if ! getent group pyite >/dev/null; then groupadd --system pyite && touch "$STATE/made-group"; fi
  if ! id pyite-ui >/dev/null 2>&1; then
    useradd --system --gid pyite --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin pyite-ui \
      && touch "$STATE/made-user"
  fi
  if [[ "$TARGET_USER" != root ]] && ! id -nG "$TARGET_USER" | tr ' ' '\n' | grep -qx pyite; then
    usermod -aG pyite "$TARGET_USER" && printf '%s\n' "$TARGET_USER" > "$STATE/added-member"
  fi
  local_run_on   # before the folders are recorded and shared: .run is then the VM's own copy
  save_folders
  share_with_group
  mkdir -p /var/log/pyite && chmod 750 /var/log/pyite
  cat > /etc/systemd/system/pyite-rootd.socket <<UNIT
[Unit]
Description=PYITE root helper socket (ADR-0022)

[Socket]
ListenStream=/run/pyite/rootd.sock
SocketUser=root
SocketGroup=pyite
SocketMode=0660
DirectoryMode=0755

[Install]
WantedBy=sockets.target
UNIT
  cat > /etc/systemd/system/pyite-rootd.service <<UNIT
[Unit]
Description=PYITE root helper (ADR-0022)
Requires=pyite-rootd.socket
After=pyite-rootd.socket docker.service pyite-run-local.service
RequiresMountsFor=$REPO

[Service]
WorkingDirectory=$REPO
ExecStart=$REPO/labctl/labctl rootd
UMask=0002
# a running containerlab deploy finishes when the helper restarts; the helper follows lab events from boot
KillMode=process
Restart=always
RestartSec=2

[Install]
WantedBy=multi-user.target
UNIT
  mkdir -p "$(dirname "$DROPIN")"
  cat > "$DROPIN" <<UNIT
# written by scripts/root-helper.sh because root_helper is on (ADR-0022)
[Unit]
Wants=pyite-rootd.socket
After=pyite-rootd.socket pyite-run-local.service

[Service]
User=pyite-ui
Group=pyite
UMask=0002
NoNewPrivileges=yes
CapabilityBoundingSet=
AmbientCapabilities=
ProtectSystem=strict
ProtectHome=read-only
ReadWritePaths=${FOLDERS[*]}
PrivateTmp=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectKernelLogs=yes
ProtectControlGroups=yes
ProtectClock=yes
RestrictSUIDSGID=yes
RestrictNamespaces=yes
RestrictRealtime=yes
LockPersonality=yes
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6
SystemCallArchitectures=native
UNIT
  systemctl daemon-reload
  systemctl enable --now pyite-rootd.socket >/dev/null 2>&1 \
    || echo "warn: the root helper socket did not start (journalctl -u pyite-rootd.socket)"
  # started now and at boot, not only on the first call: it follows lab events (labctl agent's job)
  systemctl enable pyite-rootd.service >/dev/null 2>&1
  systemctl restart pyite-rootd.service \
    || echo "warn: the root helper did not start (journalctl -u pyite-rootd)"
  systemctl try-restart pyite-ui 2>/dev/null
  exit 0
fi

if [[ -f "$DROPIN" || -f /etc/systemd/system/pyite-rootd.socket || -d "$STATE" || -f "/etc/systemd/system/$RUN_UNIT" ]]; then
  log "Root helper off: the web UI runs as root again"
  rm -f "$DROPIN"
  rmdir "$(dirname "$DROPIN")" 2>/dev/null
  systemctl disable --now pyite-rootd.socket pyite-rootd.service >/dev/null 2>&1 || true
  rm -f /etc/systemd/system/pyite-rootd.socket /etc/systemd/system/pyite-rootd.service
  systemctl daemon-reload
  systemctl try-restart pyite-ui 2>/dev/null
  if [[ -d "$STATE" ]]; then
    restore_folders
    [[ -f "$STATE/added-member" ]] && gpasswd -d "$(cat "$STATE/added-member")" pyite >/dev/null 2>&1
    [[ -f "$STATE/made-user" ]] && userdel pyite-ui 2>/dev/null
    [[ -f "$STATE/made-group" ]] && groupdel pyite 2>/dev/null
    rm -rf "$STATE" /var/lib/pyite/stage
  fi
  local_run_off   # after the folders' groups and modes are back, so the host gets them as they were
  rm -rf /run/pyite                       # the socket's folder (systemd leaves it)
  rmdir /var/lib/pyite 2>/dev/null        # unless a pack allowance is kept there (allowed.json)
fi
exit 0
