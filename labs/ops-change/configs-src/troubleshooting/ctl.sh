#!/bin/bash
# ctl: your workstation. Python with pynetbox, Git, curl, jq and OpenSSH are in the image (pyite/auto); this script
# gives ctl its address on the ops LAN, your SSH key for the routers, the NetBox and Gitea logins, the team's tools
# (chg, chg-check, chg-watch, pr, probe-history: configs/tools, bound at /opt/copperleaf/tools), loads Copperleaf's
# fixture into NetBox once it answers (nb-seed), and clones netops/network into /root/network.
ip addr add 192.168.0.10/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up   # the same MTU as sw1, or full-size packets are lost on the bridge
ip -6 route del default dev eth0 2>/dev/null

# SSH: `ssh core2 'show ip ospf neighbor'` logs in as netops with your key and runs that FRR command (netops' login
# shell is vtysh). A test key pair for this lab only; the routers trust its public half.
mkdir -p /root/.ssh && chmod 700 /root/.ssh
install -m 600 /opt/copperleaf/keys/you /root/.ssh/id_ed25519
install -m 644 /opt/copperleaf/keys/you.pub /root/.ssh/id_ed25519.pub
cat > /root/.ssh/config <<'CONF'
Host edge1 edge2 core1 core2
  User netops
  BatchMode yes
  ConnectTimeout 5
  StrictHostKeyChecking accept-new
  LogLevel ERROR
CONF

# NetBox and Gitea: where they are, and test credentials for this lab only. NetBox's token is the superuser admin's,
# made when pyite/netbox-db's database was built (web login admin / netbox-lab-pw); Gitea's login is you / you-lab-pw1.
mkdir -p /root/changes /etc/copperleaf
cat > /etc/copperleaf/env <<'ENV'
# NetBox's address and API token (pynetbox, nb-seed); Gitea's address and your login
export NETBOX_URL=http://netbox
export NETBOX_TOKEN=nbt_pyitelabkey1.pyitelabtoken0123456789abcdefghijklmnopq
export GITEA_URL=http://git:3000
export GITEA_USER=you
ENV
grep -q copperleaf/env /root/.bashrc 2>/dev/null || echo '. /etc/copperleaf/env' >> /root/.bashrc
git config --global user.name you
git config --global user.email you@copperleaf.test
git config --global init.defaultBranch main
git config --global credential.helper store
printf 'http://you:you-lab-pw1@git:3000\n' > /root/.git-credentials; chmod 600 /root/.git-credentials

# the team's tools, on the PATH under their own names
for t in chg chg-check chg-watch pr nb-seed; do ln -sf /opt/copperleaf/tools/$t /usr/local/bin/$t; done

# probe-history: what the customers saw, every second, into /var/log/probe-history.jsonl (chg-watch and chg-check
# read it)
cat > /etc/systemd/system/probe-history.service <<'UNIT'
[Unit]
Description=probe-history: the customers' probe results, every second (lab module ops-change)
[Service]
ExecStart=/opt/copperleaf/tools/probe-history
Restart=always
RestartSec=2
UNIT
systemctl daemon-reload
systemctl start probe-history.service

# nb-wait: wait until NetBox has Copperleaf's data (nb-seed wrote /run/pyite-nb-seeded)
cat > /usr/local/bin/nb-wait <<'SH2'
#!/bin/sh
for i in $(seq 1 150); do [ -s /run/pyite-nb-seeded ] && exit 0; sleep 2; done
echo "NetBox has no Copperleaf data yet (nb-seed: /var/log/nb-seed.log)" >&2; exit 1
SH2
chmod 755 /usr/local/bin/nb-wait
rm -f /run/pyite-nb-seeded
systemd-run --quiet --collect --unit nb-seed bash -c '. /etc/copperleaf/env; PYTHONUNBUFFERED=1 /opt/copperleaf/tools/nb-seed /opt/copperleaf/copperleaf-netbox.yml > /var/log/nb-seed.log 2>&1'

# once Gitea answers: your API token (~/.config/gitea/token, for chg and pr) and your clone of netops/network
systemd-run --quiet --collect --unit gitea-login --setenv=HOME=/root bash -c 'mkdir -p /root/.config/gitea
  for i in $(seq 150); do   # Gitea answers and your account exists
    [ -s /root/.config/gitea/token ] && break
    curl -sS --max-time 20 --retry 3 -u you:you-lab-pw1 -H "Content-Type: application/json" -X POST \
      http://git:3000/api/v1/users/you/tokens -d "{\"name\": \"ctl-$(date +%s)\", \"scopes\": [\"write:issue\", \"write:repository\", \"read:user\", \"read:organization\"]}" \
      | jq -r ".sha1 // empty" > /root/.config/gitea/token.new 2>/dev/null || true
    [ -s /root/.config/gitea/token.new ] && mv /root/.config/gitea/token.new /root/.config/gitea/token
    sleep 2
  done
  chmod 600 /root/.config/gitea/token 2>/dev/null || { echo "gitea-login: no token from Gitea after 300 s"; exit 1; }
  T=$(cat /root/.config/gitea/token)
  for i in $(seq 300); do   # git.sh gives netops/network its description last, once the colleagues are watching
    d=$(curl -s --max-time 10 -H "Authorization: token $T" http://git:3000/api/v1/repos/netops/network | jq -r ".description // empty" 2>/dev/null || true)
    [ -n "$d" ] && break; sleep 2
  done
  [ -n "$d" ] || { echo "gitea-login: git.sh never finished (netops/network has no description after 600 s)"; exit 1; }
  echo "gitea-login: token saved, git.sh done"
  [ -d /root/network/.git ] || git clone -q http://git:3000/netops/network.git /root/network'
true
