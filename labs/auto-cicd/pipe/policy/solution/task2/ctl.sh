# Task 2: make the template meet the rules on the same pull request, merge it, promote it, require the check
R=/root/routers; for i in $(seq 180); do [ -d $R/.git ] && break; sleep 1; done; cd $R
T=$(cat ~/.config/gitea/token); U=http://git:3000/api/v1/repos/netops/routers
api() { m=$1; p=$2; shift 2; curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$U$p" "$@"; }
# promote: a pull request from main into prod, merged as a fast-forward once alex approved it
promote() {
  for i in $(seq 60); do   # main's staging deploy first
    st=$(api GET "/commits/$(api GET /branches/main | jq -r .commit.id)/statuses?limit=50" | jq -r '[.[] | select(.context == "pipeline / staging (push)")] | sort_by(-.id) | .[0].status // "none"')
    [ "$st" = success ] && break; sleep 3
  done
  [ "$(api GET /branches/main | jq -r .commit.id)" = "$(api GET /branches/prod | jq -r .commit.id)" ] && return 0
  n=$(api GET "/pulls?state=open&limit=50" | jq -r '[.[] | select(.head.label == "main" and .base.ref == "prod")][0].number // empty')
  [ -n "$n" ] || n=$(pr promote | sed -n 's/^#\([0-9]*\).*/\1/p')
  pr merge "$n" fast-forward-only
}
git fetch -q origin
if ! git show origin/main:templates/frr.conf.j2 | grep -q maximum-prefix; then
  git switch -q -C policy-stage origin/policy-stage
  cat > templates/frr.conf.j2 <<'EOF_T'
frr defaults traditional
hostname {{ hostname }}
service integrated-vtysh-config
!
interface lo
 ip address {{ router_id }}/32
!
interface eth2
 description to {{ peer_hostname }}
 ip address {{ address }}
!
{% for p in originate %}
ip route {{ p }} blackhole
!
{% endfor %}
! Import policy: from the peer, only loopbacks (/32) and customer space (up to /24) of the address plan
ip prefix-list from-peer seq 5 permit 10.255.0.0/16 ge 32
ip prefix-list from-peer seq 10 permit 10.1.0.0/16 le 24
! Export policy: this router's own loopback and the prefixes it originates, nothing it only learned
ip prefix-list to-peer seq 5 permit {{ router_id }}/32
{% for p in originate %}
ip prefix-list to-peer seq {{ loop.index * 5 + 5 }} permit {{ p }}
{% endfor %}
!
route-map peer-in permit 10
 match ip address prefix-list from-peer
!
route-map peer-out permit 10
 match ip address prefix-list to-peer
!
router bgp {{ asn }}
 bgp router-id {{ router_id }}
 neighbor {{ peer }} remote-as {{ peer_asn }}
 neighbor {{ peer }} description {{ peer_hostname }}
 !
 address-family ipv4 unicast
  network {{ router_id }}/32
{% for p in originate %}
  network {{ p }}
{% endfor %}
  neighbor {{ peer }} route-map peer-in in
  neighbor {{ peer }} route-map peer-out out
  neighbor {{ peer }} maximum-prefix {{ max_prefix | default(100) }}
 exit-address-family
!
EOF_T
  git commit -qam "template: import and export policy and a prefix limit on the eBGP neighbor" && git push -q -u origin policy-stage
  git switch -q main
fi
n=$(api GET "/pulls?state=all&limit=50" | jq -r '[.[] | select(.head.label == "policy-stage")][0].number // empty')
[ "$(api GET /pulls/$n | jq -r .merged)" = true ] || pr merge "$n"
promote
rule='{"rule_name": "main", "enable_push": false, "enable_force_push": false, "required_approvals": 1,
  "dismiss_stale_approvals": true, "block_on_rejected_reviews": true, "enable_status_check": true,
  "status_check_contexts": ["pipeline / lint (pull_request)", "pipeline / validate (pull_request)", "pipeline / policy (pull_request)"]}'
api PATCH /branch_protections/main -d "$rule" >/dev/null
git fetch -q origin; git reset -q --hard origin/main
