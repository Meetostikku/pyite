#!/bin/bash
# git: the team's Gitea server, the forge the router repository lives on. Gitea is a single binary in the image
# (pyite/auto, with a git system account); this script gives git its address on the management LAN, writes Gitea's
# configuration (offline, no web installer), starts it, and makes the accounts, the organization and the empty
# repository the labs use. Then it starts alex-bot, which plays the colleague alex.
# lab setup plumbing (#1937): the bounded Gitea wait, checked API calls and /var/log/pyite-setup.log, shared
# by every Gitea lab (images/auto/gitea-setup.sh)
. /usr/local/lib/pyite/gitea-setup.sh
gitea_setup_begin
ip addr add 192.168.0.20/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up   # the same MTU as sw1, or full-size packets are lost on the bridge
ip -6 route del default dev eth0 2>/dev/null

GITEA=$(command -v gitea || echo /usr/local/bin/gitea)
g() { runuser -u git -- "$GITEA" --config /etc/gitea/app.ini --work-path /var/lib/gitea "$@"; }   # Gitea refuses root
mkdir -p /etc/gitea /var/lib/gitea/custom /var/lib/gitea/data /var/lib/gitea/log
chown -R git:git /var/lib/gitea && chmod 750 /var/lib/gitea

# app.ini: written here, so Gitea's web installer never runs (INSTALL_LOCK). Each key is in Gitea's configuration
# cheat sheet (docs.gitea.com/administration/config-cheat-sheet).
cat > /etc/gitea/app.ini <<INI
APP_NAME = netops Gitea
RUN_USER = git
RUN_MODE = prod
WORK_PATH = /var/lib/gitea

[server]
HTTP_ADDR = 0.0.0.0
HTTP_PORT = 3000
; the address clones and links use; the lab names this node git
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

[actions]
ENABLED = false

[log]
MODE = console
LEVEL = Warn
INI
chown root:git /etc/gitea /etc/gitea/app.ini && chmod 750 /etc/gitea && chmod 640 /etc/gitea/app.ini

# Gitea as a systemd service: the image's gitea.service (left disabled there) runs
# /usr/local/bin/gitea web --config /etc/gitea/app.ini as the git account, in /var/lib/gitea.
systemctl start gitea.service
gitea_wait

# Accounts, made with Gitea's own command line as the git account. Test passwords for this lab series only:
#   admin       the site administrator
#   sam         you: an owner of the netops organization
#   alex        your colleague (alex-bot below acts for him)
#   router-bot  what r1 and r2's agent reads the repository with: read access only
g admin user create --admin --username admin --password Admin-lab-pw1 --email admin@netops.test --must-change-password=false
g admin user create --username sam --password sam-lab-pw1 --email sam@netops.test --must-change-password=false
g admin user create --username alex --password alex-lab-pw1 --email alex@netops.test --must-change-password=false
g admin user create --username router-bot --password router-bot-lab-pw1 --email router-bot@netops.test --must-change-password=false
umask 077
g admin user generate-access-token --username admin --token-name lab-setup --scopes all --raw > /root/.gitea-admin-token
g admin user generate-access-token --username alex --token-name alex-bot --scopes write:repository,write:issue,read:user --raw > /root/.gitea-alex-token
umask 022
api() { gitea_call admin "$@"; }   # one call as the site administrator (gitea-setup.sh)
api POST /orgs -d '{"username":"netops","full_name":"Network operations","visibility":"private"}'
owners=$(curl -sS -H "Authorization: token $(cat /root/.gitea-admin-token)" http://127.0.0.1:3000/api/v1/orgs/netops/teams \
         | jq -r '.[] | select(.name == "Owners") | .id')
api PUT "/teams/$owners/members/sam"
api POST /orgs/netops/repos -d '{"name":"routers","description":"r1 and r2: data, template and rendered FRR configuration","private":true}'
api PUT /repos/netops/routers/collaborators/alex -d '{"permission":"write"}'
api PUT /repos/netops/routers/collaborators/router-bot -d '{"permission":"read"}'

# alex-bot: plays alex. He reviews sam's pull requests (approves when tools/render.py --check passes on them), opens
# a change of his own once main is protected and sam has a pull request open, and fixes it when sam requests changes.
mkdir -p /var/lib/alex-bot
cat > /usr/local/bin/alex-bot <<'PY'
#!/opt/pyite/venv/bin/python3
"""alex-bot: the colleague alex, as a small program that polls Gitea's API every 5 seconds (lab series gitops-repo)."""
import pathlib, subprocess, time
import requests

API = "http://127.0.0.1:3000/api/v1"
REPO = "netops/routers"
TOKEN = open("/root/.gitea-alex-token").read().strip()
H = {"Authorization": "token " + TOKEN}
# reading a branch protection rule needs a repository admin; alex has write access only, so the bot asks as admin
ADMIN = {"Authorization": "token " + open("/root/.gitea-admin-token").read().strip()}
WORK = pathlib.Path("/var/lib/alex-bot/routers")
URL = f"http://alex:{TOKEN}@127.0.0.1:3000/{REPO}.git"
BRANCH = "alex/r2-office"
OPENED = pathlib.Path("/var/lib/alex-bot/opened")
GOOD, TYPO = "10.2.2.0/24", "10.2.20.0/24"


def get(path):
    r = requests.get(API + path, headers=H, timeout=10)
    return r.json() if r.ok else None


def post(path, body):
    return requests.post(API + path, headers=H, json=body, timeout=10)


def git(*args):
    return subprocess.run(["git", "-C", str(WORK), *args], capture_output=True, text=True, timeout=60)


def checkout(ref):
    """A clean working tree at ref (a branch, or refs/pull/N/head) in alex's own clone."""
    if not (WORK / ".git").exists():
        subprocess.run(["git", "clone", "-q", URL, str(WORK)], capture_output=True, timeout=60)
        git("config", "user.name", "alex")
        git("config", "user.email", "alex@netops.test")
    if git("fetch", "-q", "--force", "origin", ref).returncode:
        return False
    git("checkout", "-q", "--force", "--detach", "FETCH_HEAD")
    return True


def render_ok():
    return subprocess.run(["python3", "tools/render.py", "--check"], cwd=WORK, capture_output=True).returncode == 0


def review_sams(pr):
    """Read each new head commit of sam's pull requests once: approve, or ask for a render."""
    head = pr["head"]["sha"]
    reviews = get(f"/repos/{REPO}/pulls/{pr['number']}/reviews") or []
    if any(r["user"]["login"] == "alex" and r["commit_id"] == head for r in reviews):
        return
    if not checkout(f"refs/pull/{pr['number']}/head"):
        return
    if render_ok():
        post(f"/repos/{REPO}/pulls/{pr['number']}/reviews",
             {"event": "APPROVED", "body": "Read the diff, and tools/render.py --check passes on it. Looks right to me."})
    else:
        post(f"/repos/{REPO}/pulls/{pr['number']}/reviews",
             {"event": "REQUEST_CHANGES", "body": "The rendered frr.conf files don't match hosts/: run tools/render.py and commit the result."})


def open_own_change():
    OPENED.touch()   # alex proposes this change once, whatever happens to it later
    if not checkout("main"):
        return
    git("switch", "-q", "--force", "-C", BRANCH)
    f = WORK / "hosts" / "r2.yaml"
    f.write_text(f.read_text().replace("originate: []", f"originate:\n  - {TYPO}"))
    subprocess.run(["python3", "tools/render.py"], cwd=WORK, capture_output=True)
    git("commit", "-q", "-am", "r2: advertise the new office LAN")
    git("push", "-q", "--force", "origin", BRANCH)
    post(f"/repos/{REPO}/pulls", {"title": f"r2: advertise the new office LAN {GOOD}", "head": BRANCH, "base": "main",
         "body": f"The office behind r2 gets {GOOD}. This adds it to r2's originate list, so r2 routes it to a "
                 "blackhole and announces it to r1 in BGP. Rendered with tools/render.py."})


def fix_own_change(pr):
    reviews = get(f"/repos/{REPO}/pulls/{pr['number']}/reviews") or []
    asked = [r for r in reviews if r["user"]["login"] == "sam" and r["state"] == "REQUEST_CHANGES" and not r.get("dismissed")]
    if not asked or not checkout(BRANCH):
        return
    git("switch", "-q", "--force", "-C", BRANCH)
    changed = False
    for name in ("hosts/r2.yaml", "r2/frr.conf"):
        f = WORK / name
        if TYPO in f.read_text():
            f.write_text(f.read_text().replace(TYPO, GOOD))
            changed = True
    if changed:
        git("commit", "-q", "-am", f"r2: the office LAN is {GOOD}, not {TYPO}")
        git("push", "-q", "origin", BRANCH)
        post(f"/repos/{REPO}/issues/{pr['number']}/comments", {"body": f"Good catch, thanks: it is {GOOD}. Fixed in the new commit."})


while True:
    try:
        prs = get(f"/repos/{REPO}/pulls?state=all&limit=50") or []
        for pr in prs:
            if pr["state"] == "open" and pr["user"]["login"] == "sam" and pr["base"]["ref"] == "main":
                review_sams(pr)
        # the label keeps the branch's name after the branch is deleted (head.ref then reads refs/pull/N/head)
        mine = [pr for pr in prs if pr["head"]["label"] == BRANCH]
        r = requests.get(f"{API}/repos/{REPO}/branch_protections/main", headers=ADMIN, timeout=10)
        protected = r.ok
        if not mine and not OPENED.exists() and protected and any(pr["user"]["login"] == "sam" for pr in prs):
            open_own_change()
        for pr in mine:
            if pr["state"] == "open":
                fix_own_change(pr)
    except (requests.RequestException, OSError, ValueError, KeyError):
        pass
    time.sleep(5)
PY
chmod 755 /usr/local/bin/alex-bot
cat > /etc/systemd/system/alex-bot.service <<'UNIT'
[Unit]
Description=alex-bot: the colleague alex (lab series gitops-repo)
After=gitea.service
[Service]
ExecStart=/usr/local/bin/alex-bot
Restart=always
RestartSec=5
UNIT
systemctl daemon-reload
systemctl start alex-bot.service
gitea_require netops/routers
gitea_setup_done
