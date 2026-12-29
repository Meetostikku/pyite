# Ticket 3: the workflow generates into docs/ and publishes that: generate into site/ and publish site/
set -eu
# gitnet WHAT CMD...: a git call to git:3000, at most 60 s a try and one retry, then stop with a message (#1999)
gitnet() { local what=$1 n; shift
  for n in 1 2; do
    echo "solution: $what (try $n of 2, at most 60 s)"
    [ "$1" = clone ] && rm -rf /root/netops-docs
    timeout 60 git "$@" && return 0
    echo "solution: $what: failed or took over 60 s"
  done
  echo "solution: gave up: $what (git:3000 did not answer)"; exit 1; }
# NetBox and Copperleaf's data in it first (nb-wait, up to 300 s): on a busy machine NetBox has taken minutes (#1962)
echo "solution: waiting for NetBox and Copperleaf's data in it (nb-wait, at most 300 s)"
nb-wait 300 || { echo "solution: NetBox has no Copperleaf data after 300 s"; exit 1; }
echo "solution: NetBox has Copperleaf's data"
. /root/docs/env
echo "solution: Ticket 3, step 1/3, the workflow writes and adds site/"
[ -d /root/netops-docs/.git ] || gitnet "clone netops/docs" clone -q http://git:3000/netops/docs.git /root/netops-docs
cd /root/netops-docs
gitnet "pull netops/docs" pull -q --rebase
sed -i 's|tools/docs-generate -o docs --discovery|tools/docs-generate -o site --discovery|; s|          git add docs$|          git add site|' .gitea/workflows/docs.yaml
git add .gitea/workflows/docs.yaml
git diff --cached --quiet || git commit -q -m "docs pipeline: publish to site/, where the docs live"
newest() { r=$(gitea-api GET "/repos/netops/docs/actions/runs?limit=1") || return 1; echo "$r" | jq -r '.workflow_runs[0].id // 0'; }
before=$(newest)
echo "solution: Ticket 3, step 2/3, push (a changed workflow starts a run; otherwise start one)"
gitnet "push to netops/docs" push -q origin main
sleep 10
now=$(newest)
[ "$now" -gt "$before" ] || gitea-api POST /repos/netops/docs/actions/workflows/docs.yaml/dispatches '{"ref":"main"}' >/dev/null
echo "solution: Ticket 3, step 3/3, the run (docs-check waits for it if it takes longer)"
# joblog: the failed run's job log, so a test log says which step failed and why (#2750)
joblog() { id=$(newest); j=$(gitea-api GET "/repos/netops/docs/actions/runs/$id/jobs" | jq -r '.jobs[0].id // empty') || return 0
  [ -n "$j" ] && gitea-api GET "/repos/netops/docs/actions/jobs/$j/logs" | sed -E 's/^[0-9T:.-]+Z //' | tail -40 | sed 's/^/    run log: /'
  return 0; }
rc=0; docs-wait-run "$before" 80 || rc=$?
if [ "$rc" -eq 1 ]; then
  # a failed run on a busy machine: show why, then run the workflow once more, as anyone would (#2750)
  joblog
  before=$(newest)
  echo "solution: Ticket 3, the run failed: start it once more"
  gitea-api POST /repos/netops/docs/actions/workflows/docs.yaml/dispatches '{"ref":"main"}' >/dev/null
  rc=0; docs-wait-run "$before" 120 || rc=$?
  [ "$rc" -ne 1 ] || joblog
fi
[ "$rc" -ne 1 ]
