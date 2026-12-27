# gitea-setup.sh: what every Gitea lab's setup (configs/git.sh, run once when the git node starts) shares. Sourced,
# not run:   . /usr/local/lib/pyite/gitea-setup.sh
#
#   gitea_setup_begin        everything the script prints from here on also goes to /var/log/pyite-setup.log
#   gitea_wait [SECONDS]     wait for Gitea's API (default 300 s); stop the setup with a clear message if it never
#                            answers. Its first start can take minutes on a busy machine (#1937).
#   gitea_call USER METHOD PATH [curl options]
#                            one API call with /root/.gitea-USER-token. A refusal is printed with its HTTP status
#                            and returns 1; a second run of the setup, after a restart, gets "already exists"
#                            answers, so a refusal alone doesn't stop it.
#   gitea_require OWNER/REPO...
#                            each repository must be on Gitea now, or the setup failed: stop it, saying so
#   gitea_setup_done         the setup finished
#
# /run/pyite-setup.status says how the last setup ended: running, ok, or "failed: why". A lab never comes up
# half-built in silence: a failed setup exits 1 and says why, in the log and in the status file.
PYITE_SETUP_LOG=/var/log/pyite-setup.log
PYITE_SETUP_STATUS=/run/pyite-setup.status
GITEA_API=http://127.0.0.1:3000/api/v1

gitea_setup_begin() {
  exec > >(tee -a "$PYITE_SETUP_LOG") 2>&1
  echo running > "$PYITE_SETUP_STATUS"
  echo "== $(date -u +%Y-%m-%dT%H:%M:%SZ) git setup: setup starts"
}

gitea_fail() {
  echo "git setup: $*" >&2
  echo "failed: $*" > "$PYITE_SETUP_STATUS"
  exit 1
}

gitea_wait() {
  local limit=${1:-300} t0=$SECONDS
  until curl -sf -m 5 http://127.0.0.1:3000/api/healthz >/dev/null; do
    [ $((SECONDS - t0)) -lt "$limit" ] || gitea_fail "Gitea did not answer in $limit s (journalctl -u gitea)"
    sleep 1
  done
  echo "git setup: Gitea answered after $((SECONDS - t0)) s"
}

gitea_call() {
  local u=$1 m=$2 p=$3 c out
  shift 3
  out=$(mktemp)
  c=$(curl -sS -m 30 --retry 3 --retry-connrefused -o "$out" -w '%{http_code}' \
        -H "Authorization: token $(cat "/root/.gitea-$u-token")" -H "Content-Type: application/json" \
        -X "$m" "$GITEA_API$p" "$@")
  case $c in
    2??) rm -f "$out"; return 0 ;;
  esac
  echo "git setup: $m $p: HTTP $c $(head -c 200 "$out")" >&2
  rm -f "$out"
  return 1
}

gitea_require() {
  local r
  for r in "$@"; do
    curl -sf -m 30 --retry 3 -o /dev/null -H "Authorization: token $(cat /root/.gitea-admin-token)" "$GITEA_API/repos/$r" ||
      gitea_fail "$r is not on Gitea: the setup failed (the lines above say where)"
  done
}

gitea_setup_done() {
  echo ok > "$PYITE_SETUP_STATUS"
  echo "== $(date -u +%Y-%m-%dT%H:%M:%SZ) git setup: setup done"
}
