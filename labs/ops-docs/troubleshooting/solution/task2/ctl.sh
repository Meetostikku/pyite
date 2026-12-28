# Ticket 2: netops/docs' generator draws every cable but decommissioning ones: draw connected cables only again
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
echo "solution: Ticket 2, step 1/2, the generator's cable filter"
[ -d /root/netops-docs/.git ] || gitnet "clone netops/docs" clone -q http://git:3000/netops/docs.git /root/netops-docs
cd /root/netops-docs
gitnet "pull netops/docs" pull -q --rebase
sed -i 's/for c in m\["cables"\] if c\["status"\] != "decommissioning"}/for c in m["cables"] if c["status"] == "connected"}/' tools/docs-generate
git add tools/docs-generate
git diff --cached --quiet || git commit -q -m "docs-generate: draw connected cables only (a planned cable doesn't exist yet)"
gitnet "push to netops/docs" push -q origin main
echo "solution: Ticket 2, step 2/2, the planned cable is not drawn"
tools/docs-generate -o /tmp/gen-check >/dev/null
! grep -q 'taillabel="eth5", headlabel="eth5"' /tmp/gen-check/network.dot
