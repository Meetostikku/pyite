#!/bin/sh
# r1 and r2's management plane: an address on the management LAN, and the GitOps agent, which keeps the router's
# FRR configuration equal to its file on main in Gitea (netops/routers, <router>/frr.conf).
# The address is set in the Linux kernel, not in FRR, like a management port the routing configuration never touches.
n=$(hostname | tr -dc 0-9)                 # r1 -> 1
ip addr add 192.168.0.$n/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip route del default dev eth0 2>/dev/null

# Secrets the agent puts into the file from Git before it applies it: one NAME=value per line. They live on the
# router only, never in the repository (the file in Git says ${BGP_R1_R2}). A test value for this lab series only.
mkdir -p /etc/gitops /run/gitops
[ -f /etc/gitops/secrets ] || printf 'BGP_R1_R2=Rk7-bgp-2025\n' > /etc/gitops/secrets
chmod 600 /etc/gitops/secrets
# router-bot: the Gitea account the agent reads the repository with (read access only). A test password for this
# lab series only; the agent trades it for an access token once and then uses only the token.
printf 'router-bot\nrouter-bot-lab-pw1\n' > /etc/gitops/login
chmod 600 /etc/gitops/login

cat > /usr/local/bin/gitops-agent <<'PY'
#!/usr/bin/env python3
"""gitops-agent: pull this router's configuration from Git and apply it (a pull-based GitOps agent).

Every 10 seconds it asks Gitea for <hostname>/frr.conf on the branch main of netops/routers. When that file, with
the router's own secrets filled in, differs from what it last applied, it applies it with FRR's frr-reload.py,
which changes only the lines that differ. The log is /var/log/gitops-agent.log; /run/gitops/applied holds the
commit it applied last."""
import base64, hashlib, json, os, socket, string, subprocess, time, urllib.error, urllib.request

GITEA = "http://git:3000/api/v1"
REPO = "netops/routers"
HOST = socket.gethostname()
FILE = f"{HOST}/frr.conf"
EVERY = 10


def log(msg):
    with open("/var/log/gitops-agent.log", "a") as f:
        f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + msg + "\n")


def call(method, path, token=None, login=None, body=None):
    req = urllib.request.Request(GITEA + path, method=method,
                                 data=json.dumps(body).encode() if body is not None else None)
    req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", "token " + token)
    elif login:
        req.add_header("Authorization", "Basic " + base64.b64encode(":".join(login).encode()).decode())
    with urllib.request.urlopen(req, timeout=5) as r:
        return json.loads(r.read() or b"null")


def get_token():
    """The read token, from /etc/gitops/token, or a new one made with router-bot's password."""
    try:
        return open("/etc/gitops/token").read().strip()
    except FileNotFoundError:
        pass
    login = open("/etc/gitops/login").read().split()
    name = f"agent-{HOST}"
    try:
        call("DELETE", f"/users/{login[0]}/tokens/{name}", login=login)   # left over from an earlier start
    except urllib.error.HTTPError:
        pass
    tok = call("POST", f"/users/{login[0]}/tokens", login=login,
               body={"name": name, "scopes": ["read:repository"]})["sha1"]
    with open("/etc/gitops/token", "w") as f:
        f.write(tok + "\n")
    log(f"made access token {name} (read:repository) for {login[0]}")
    return tok


def secrets():
    out = {}
    for line in open("/etc/gitops/secrets"):
        if "=" in line and not line.lstrip().startswith("#"):
            k, v = line.rstrip("\n").split("=", 1)
            out[k.strip()] = v
    return out


applied, last_problem = None, None
while True:
    problem = None
    try:
        f = call("GET", f"/repos/{REPO}/contents/{FILE}?ref=main", token=get_token())
        text = string.Template(base64.b64decode(f["content"]).decode()).substitute(secrets())
        digest = hashlib.sha256(text.encode()).hexdigest()
        if digest != applied:
            with open("/run/gitops/desired.conf", "w") as out:
                out.write(text)
            r = subprocess.run(["python3", "/usr/lib/frr/frr-reload.py", "--reload", "/run/gitops/desired.conf"],
                               capture_output=True, text=True, timeout=60)
            if r.returncode == 0:
                applied = digest
                with open("/run/gitops/applied", "w") as out:
                    out.write(f["last_commit_sha"] + "\n")
                log(f"applied {FILE} from main@{f['last_commit_sha'][:10]}")
            else:
                problem = f"frr-reload.py failed on main@{f['last_commit_sha'][:10]}: " + \
                          (r.stderr.strip().splitlines() or ["no output"])[-1]
    except urllib.error.HTTPError as e:
        if e.code == 401:
            problem = "Gitea refused the login or the token (401): a new token on the next poll"
            try:
                os.remove("/etc/gitops/token")
            except FileNotFoundError:
                pass
        elif e.code == 404:
            problem = f"no {FILE} on main in {REPO} yet (404)"
        else:
            problem = f"Gitea answered {e.code}"
    except KeyError as e:
        problem = f"{FILE} names the secret {e} that /etc/gitops/secrets doesn't hold: nothing applied"
    except (OSError, ValueError) as e:
        problem = f"can't reach Gitea: {e}"
    if problem and problem != last_problem:
        log(problem)
    last_problem = problem
    time.sleep(EVERY)
PY
chmod 755 /usr/local/bin/gitops-agent
nohup /usr/local/bin/gitops-agent >/dev/null 2>&1 &
