# srv1: the office server. The processes the four labs of this series look at are started here.
# Each one is a small lab-made program (a shell script, or a copy of a standard tool under a new name),
# started in its own session with setsid, so it outlives this script and is adopted by process 1.
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
mkdir -p /root/answers
id bob >/dev/null 2>&1 || useradd -m -s /bin/bash bob

cd /
# --- lab 1 (ps-signals) -------------------------------------------------------------------------
# tallyd: counts visitors and writes a line to its log every 5 seconds. It reads its settings at start
# and again whenever it gets SIGHUP, and saves and exits cleanly on SIGTERM.
cat > /etc/tallyd.conf <<'EOF'
# tallyd settings, read at start and on SIGHUP
greeting="Welcome to the office"
EOF
cat > /usr/local/bin/tallyd <<'EOF'
#!/bin/bash
# tallyd: a tiny daemon. SIGHUP: read /etc/tallyd.conf again. SIGTERM: say goodbye and exit.
log=/var/log/tallyd.log
load() { . /etc/tallyd.conf; echo "$(date +%T) tallyd[$$]: read /etc/tallyd.conf: greeting is \"$greeting\"" >> "$log"; }
trap load HUP
trap 'echo "$(date +%T) tallyd[$$]: got SIGTERM, saving counts and exiting" >> "$log"; exit 0' TERM
load
n=0
while :; do
  sleep 5 & wait $!
  n=$((n + 1)); echo "$(date +%T) tallyd[$$]: $greeting, visitor $n" >> "$log"
done
EOF
# exporter: copies a reading into a file every 2 seconds. Somebody paused it (SIGSTOP) and forgot.
cat > /usr/local/bin/exporter <<'EOF'
#!/bin/bash
# exporter: writes the load average to /var/lib/exporter/metrics every 2 seconds (listens nowhere)
mkdir -p /var/lib/exporter
while :; do
  echo "$(date +%T) load $(cut -d' ' -f1-3 /proc/loadavg)" >> /var/lib/exporter/metrics
  sleep 2
done
EOF
# reportgen: a report generator that hung. It ignores SIGTERM, as some badly written programs do.
cat > /usr/local/bin/reportgen <<'EOF'
#!/bin/bash
# reportgen: "builds the monthly report". It sets SIGTERM to be ignored, so a polite kill does nothing.
trap '' TERM
while :; do sleep 60; done
EOF
chmod 755 /usr/local/bin/tallyd /usr/local/bin/exporter /usr/local/bin/reportgen
if ! pgrep -x tallyd >/dev/null; then setsid /usr/local/bin/tallyd </dev/null >/dev/null 2>&1 & fi
if ! pgrep -x exporter >/dev/null; then
  EXPORTER_PORT=9105 EXPORTER_TOKEN=lab-token-not-a-secret setsid /usr/local/bin/exporter </dev/null >/dev/null 2>&1 &
  sleep 3; pkill -STOP -x exporter
fi
if ! pgrep -x reportgen >/dev/null; then setsid /usr/local/bin/reportgen </dev/null >/dev/null 2>&1 & fi

# --- lab 2 (priority) ---------------------------------------------------------------------------
# encoder: "converts the office's videos". It is sha1sum under another name, reading zeros forever, so it
# uses all of one processor. It is pinned to processor 0 (taskset), so it competes with whatever else the
# lab runs there and never takes more than one processor of the shared VM.
cp /usr/bin/sha1sum /usr/local/bin/encoder
if ! pgrep -x encoder >/dev/null; then setsid taskset -c 0 /usr/local/bin/encoder /dev/zero </dev/null >/dev/null 2>&1 & fi
# nightly-backup: started by hand in lab 2. It mostly waits, like a backup waiting on a slow disk.
cat > /usr/local/bin/nightly-backup <<'EOF'
#!/bin/bash
# nightly-backup: "copies the shared folders". Mostly waits, then copies, then waits again.
while :; do sleep 30; tar -czf /var/backups/srv-$(date +%H%M).tar.gz /srv 2>/dev/null; done
EOF
chmod 755 /usr/local/bin/nightly-backup
# bob runs two programs of his own: a file sync and a search indexer (both mostly idle)
for p in bob-sync bob-index; do
  printf '#!/bin/bash\n# %s: one of bob'"'"'s own programs (idle most of the time)\nwhile :; do sleep 20; done\n' "$p" > "/usr/local/bin/$p"
  chmod 755 "/usr/local/bin/$p"
  if ! pgrep -x "$p" >/dev/null; then setsid setpriv --reuid=bob --regid=bob --init-groups "/usr/local/bin/$p" </dev/null >/dev/null 2>&1 & fi
done

# --- lab 3 (jobs) -------------------------------------------------------------------------------
# pack-logs: archives /var/log slowly, printing its progress, so there is time to suspend and resume it
cat > /usr/local/bin/pack-logs <<'EOF'
#!/bin/bash
# pack-logs: archive /var/log into /var/backups/logs.tar.gz, slowly, with a progress line every 3 seconds
for pct in 10 20 30 40 50 60 70 80 90; do echo "pack-logs: ${pct}% done"; sleep 3; done
tar -czf /var/backups/logs.tar.gz /var/log 2>/dev/null
echo "pack-logs: 100% done, wrote /var/backups/logs.tar.gz"
EOF
# mirror-sync: copies the shared folder to a mirror every 10 seconds, for as long as it runs
cat > /usr/local/bin/mirror-sync <<'EOF'
#!/bin/bash
# mirror-sync: copy /srv to /var/mirror every 10 seconds and say so
mkdir -p /var/mirror
while :; do cp -a /srv/. /var/mirror/ 2>/dev/null; echo "$(date +%T) mirror-sync: copied /srv"; sleep 10; done
EOF
# watch-uploads: looks for new files in /srv/uploads every 15 seconds
cat > /usr/local/bin/watch-uploads <<'EOF2'
#!/bin/bash
# watch-uploads: report every new file in /srv/uploads, checking every 15 seconds
mkdir -p /srv/uploads; touch /run/watch-uploads.seen
while :; do
  find /srv/uploads -type f -newer /run/watch-uploads.seen -printf "watch-uploads: new file %f\n"
  touch /run/watch-uploads.seen; sleep 15
done
EOF2
chmod 755 /usr/local/bin/pack-logs /usr/local/bin/mirror-sync /usr/local/bin/watch-uploads
mkdir -p /srv/shared && echo 'minutes of the Monday meeting' > /srv/shared/minutes.txt

# --- lab 4 (proc-sysctl) ------------------------------------------------------------------------
# a local settings file someone left behind: sysctl.d files are read in name order, and later ones win
cat > /etc/sysctl.d/99-local.conf <<'EOF'
# local overrides (left by the previous administrator)
net.ipv4.icmp_echo_ignore_all = 0
EOF
true
