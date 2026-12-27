#!/bin/bash
# git: Copperleaf's Gitea (192.168.0.11:3000) and the team's tracker, netops/ops. Alertmanager's ticket receiver
# (oncall-ticket on mon) opens an issue there, labeled alert, for every warning: something that needs a person in
# working hours, not a page at night. Handover notes are issues there too (label handover).
# lab setup plumbing (#1937): the bounded Gitea wait, checked API calls and /var/log/pyite-setup.log, shared
# by every Gitea lab (images/auto/gitea-setup.sh)
. /usr/local/lib/pyite/gitea-setup.sh
gitea_setup_begin
ip addr add 192.168.0.11/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip -6 route del default dev eth0 2>/dev/null

GITEA=$(command -v gitea || echo /usr/local/bin/gitea)
g() { runuser -u git -- "$GITEA" --config /etc/gitea/app.ini --work-path /var/lib/gitea "$@"; }   # Gitea refuses root
mkdir -p /etc/gitea /var/lib/gitea/custom /var/lib/gitea/data /var/lib/gitea/log
chown -R git:git /var/lib/gitea && chmod 750 /var/lib/gitea

# app.ini: written here, so Gitea's web installer never runs (INSTALL_LOCK). Each key is in Gitea's configuration
# cheat sheet (docs.gitea.com/administration/config-cheat-sheet).
cat > /etc/gitea/app.ini <<INI
APP_NAME = Copperleaf Gitea
RUN_USER = git
RUN_MODE = prod
WORK_PATH = /var/lib/gitea

[server]
HTTP_ADDR = 0.0.0.0
HTTP_PORT = 3000
; the address clones, links and the runner use; the lab names this node git
ROOT_URL = http://git:3000/
; no CDN for the web pages' files and no Gravatar for avatars: nothing is fetched from the internet
OFFLINE_MODE = true
; Git over HTTP only, with access tokens; no SSH server
DISABLE_SSH = true
LFS_START_SERVER = false

[database]
DB_TYPE = sqlite3
PATH = /var/lib/gitea/data/gitea.db

[security]
; the configuration is final: the web installer is never offered
INSTALL_LOCK = true
SECRET_KEY = $(runuser -u git -- "$GITEA" generate secret SECRET_KEY)
INTERNAL_TOKEN = $(runuser -u git -- "$GITEA" generate secret INTERNAL_TOKEN)

[service]
; accounts are made by the administrator, never by visitors
DISABLE_REGISTRATION = true

[repository]
DEFAULT_BRANCH = main
DEFAULT_PRIVATE = private
DISABLE_MIGRATIONS = true

; no check for a newer Gitea release (it would ask dl.gitea.com)
[cron.update_checker]
ENABLED = false

[oauth2]
; Gitea as a sign-in provider for other applications: not used here
ENABLED = false
JWT_SECRET = $(runuser -u git -- "$GITEA" generate secret JWT_SECRET)

[mailer]
ENABLED = false

[packages]
ENABLED = false

; Gitea Actions: workflows in .gitea/workflows run on registered runners. An action named in a uses: line without
; a host would be fetched from this Gitea (self), never from github.com; this lab's workflows use none.
[actions]
ENABLED = true
DEFAULT_ACTIONS_URL = self

[log]
MODE = console
LEVEL = Warn
INI
chown root:git /etc/gitea /etc/gitea/app.ini && chmod 750 /etc/gitea && chmod 640 /etc/gitea/app.ini

# Gitea as a systemd service: the image's gitea.service (left disabled there) runs
# /usr/local/bin/gitea web --config /etc/gitea/app.ini as the git account, in /var/lib/gitea.
systemctl start gitea.service
gitea_wait


# Accounts, made with Gitea's own command line as the git account. Test passwords for this lab only.
#   you    the learner: on call this week, with jo           sam    network engineer
#   priya  the shop's service owner                          jo     your on-call partner
#   lee    the team's manager, the last step of the escalation
#   alertmanager   the account Alertmanager's ticket receiver opens issues as
g admin user create --admin --username admin --password Admin-lab-pw1 --email admin@copperleaf.test --must-change-password=false
for u in you sam priya jo lee alertmanager; do
  g admin user create --username $u --password $u-lab-pw1 --email $u@copperleaf.test --must-change-password=false
done
umask 077
g admin user generate-access-token --username admin --token-name lab-setup --scopes all --raw > /root/.gitea-admin-token
umask 022
api() { gitea_call admin "$@"; }   # one call as the site administrator (gitea-setup.sh)
api POST /orgs -d '{"username":"netops","full_name":"Copperleaf network operations","visibility":"private"}'
owners=$(curl --max-time 20 --retry 3 -sS -H "Authorization: token $(cat /root/.gitea-admin-token)" http://127.0.0.1:3000/api/v1/orgs/netops/teams \
         | jq -r '.[] | select(.name == "Owners") | .id')
for u in you sam jo lee; do api PUT "/teams/$owners/members/$u"; done
api POST /orgs/netops/repos -d '{"name":"ops","private":true,"auto_init":true,"description":"The team'"'"'s tracker: alerts that need a person, handovers, incidents"}'
for u in priya alertmanager; do api PUT /repos/netops/ops/collaborators/$u -d '{"permission":"write"}'; done
api POST /repos/netops/ops/labels -d '{"name":"alert","color":"#fbca04","description":"opened by Alertmanager: a warning that needs someone in working hours"}'
api POST /repos/netops/ops/labels -d '{"name":"handover","color":"#1d76db","description":"an on-call handover note: what is open, what to watch"}'
api POST /repos/netops/ops/labels -d '{"name":"incident","color":"#b60205","description":"something customers notice is broken now"}'
# last week's handover, jo to you: the shape a handover note takes on this team
H="Authorization: token $(cat /root/.gitea-admin-token)"
lid=$(curl --max-time 20 --retry 3 -sS -H "$H" "http://127.0.0.1:3000/api/v1/repos/netops/ops/labels?limit=50" | jq '[.[] | select(.name == "handover") | .id]')
curl --max-time 20 --retry 3 -sS -o /dev/null -H "$H" -H "Content-Type: application/json" -X POST "http://127.0.0.1:3000/api/v1/repos/netops/ops/issues?sudo=jo" \
  -d "$(jq -n --argjson l "$lid" '{title: "Handover: jo to you, last Friday", labels: $l, body: "## Open\n- #none: no open alerts\n\n## Watch\n- isp2 announced maintenance on their side next Tuesday 02:00-04:00 UTC: expect BGPPeerDown on edge2 (a ticket, not a page)\n\n## Done this shift\n- 3 pages, all for the flapping core link; sam replaced the cable Thursday\n"}')"
curl --max-time 20 --retry 3 -sS -o /dev/null -H "$H" -X PATCH -H "Content-Type: application/json" "http://127.0.0.1:3000/api/v1/repos/netops/ops/issues/1" -d '{"state":"closed"}'
gitea_require netops/ops
gitea_setup_done
true
