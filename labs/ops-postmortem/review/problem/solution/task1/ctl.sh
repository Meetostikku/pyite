#!/bin/bash
# Reference solution, task 1 of pm-review-problem (1: the path labels on the incidents; 2: the problem record linking
# #1, #2 and #3; 3: its known error and the label known-error; 4: the workaround runbook, merged into netops/network,
# named in the record). Safe to run twice: a label that exists is reused, and each incident's path labels are set again.
echo "solution: pm-review-problem, task 1/4 (ctl.sh on ctl)"
set -euo pipefail
for i in $(seq 300); do [ -s /root/.config/gitea/token ] && break; [ $i = 300 ] && { echo "solution: gave up waiting after about 600 s for ctl's Gitea token" >&2; exit 1; }; sleep 2; done
T=$(cat /root/.config/gitea/token)
api() {  # one Gitea API call; a refused call (HTTP 400 or more) prints the reply and fails
  local m=$1 p=$2 out code; shift 2
  out=$(curl -sS --max-time 20 --retry 3 -w "\n%{http_code}" -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "http://git:3000/api/v1/repos/netops/ops/$p" "$@") || { echo "api $m $p: no answer from Gitea" >&2; return 1; }
  code=${out##*$'\n'}; out=${out%$'\n'*}
  [ "$code" -lt 400 ] || { echo "api $m $p: HTTP $code: $out" >&2; return 1; }
  printf "%s\n" "$out"
}
for i in $(seq 200); do   # the replay opens CHG-1014's incident (#5) while the lab starts
  api GET "issues?type=issues&state=all&labels=incident&limit=50" | jq -e 'any(.[]; .title | startswith("Shop down for customers behind isp1"))' >/dev/null && break
  [ $i = 200 ] && { echo "solution: no CHG-1014 incident after about 400 s" >&2; exit 1; }; sleep 2
done
for p in isp1 isp2; do
  api GET "labels?limit=50" | jq -e --arg n "path:$p" 'any(.[]; .name == $n)' >/dev/null ||
    api POST labels -d "$(jq -n --arg n "path:$p" --arg d "the affected traffic went through $p" '{name: $n, color: "#bfd4f2", description: $d}')" >/dev/null
done
L=$(api GET "labels?limit=50")
id() { jq --arg n "$1" '.[] | select(.name == $n) | .id' <<<"$L"; }
api GET "issues?type=issues&state=all&labels=incident&limit=50" | jq -r '.[] | "\(.number)\t\(.title)"' |
while IFS=$'\t' read -r n title; do
  case $title in *"behind isp1"*) p=isp1 ;; *) p=isp2 ;; esac
  keep=$(api GET "issues/$n/labels" | jq '[.[] | select(.name | startswith("path:") | not) | .id]')
  api PUT "issues/$n/labels" -d "$(jq -n --argjson k "$keep" --argjson p "$(id path:$p)" '{labels: ($k + [$p])}')" >/dev/null
  echo "#$n path:$p $title"
done
