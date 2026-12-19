#!/bin/bash
# ctl2: your colleague Sam's controller, the same image as ctl. It has the same secrets (Sam works on prod too) and
# an SSH key ctl trusts, so Sam can copy the code from ctl. No OpenTofu code of its own at the start.
ip addr add 192.168.0.11/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip -6 route del default dev eth0 2>/dev/null
mkdir -p /root/infra/secrets && chmod 700 /root/infra/secrets
cat > /root/infra/secrets/dns.env <<'ENV'
# TSIG key for dynamic DNS updates to ns1, read by OpenTofu's dns provider (DNS_UPDATE_KEY*).
export DNS_UPDATE_KEYNAME=tofu.
export DNS_UPDATE_KEYALGORITHM=hmac-sha256
export DNS_UPDATE_KEYSECRET=Lp3h9m0bJ8x2yQpZ1v6Gk4TnR7sWc5aEfD0uYiHoKqM=
ENV
cat > /root/.pgpass <<'PGPASS'
pg:5432:tofu_prod:tofu_prod:prod-state-lab-pw
PGPASS
chmod 600 /root/.pgpass /root/infra/secrets/dns.env
grep -q infra/secrets/dns.env /root/.bashrc 2>/dev/null || echo '. /root/infra/secrets/dns.env' >> /root/.bashrc
mkdir -p /root/.ssh && chmod 700 /root/.ssh
cat > /root/.ssh/id_ed25519 <<'KEY'
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACBuuYuwDFIsUf0PP0xONaZwzkVbB7u9ogvfM90kydHygAAAAJD3x/cq98f3
KgAAAAtzc2gtZWQyNTUxOQAAACBuuYuwDFIsUf0PP0xONaZwzkVbB7u9ogvfM90kydHygA
AAAECuykS9V+QTvb9/23Z3ZS9Ga2ApnNqOGCb7YsCqQDql3m65i7AMUixR/Q8/TE41pnDO
RVsHu72iC98z3STJ0fKAAAAACHNhbUBjdGwyAQIDBAU=
-----END OPENSSH PRIVATE KEY-----
KEY
chmod 600 /root/.ssh/id_ed25519
cat > /root/.ssh/config <<'CONF'
Host ctl
  User root
  IdentityFile /root/.ssh/id_ed25519
  StrictHostKeyChecking accept-new
  BatchMode yes
  ConnectTimeout 5
  LogLevel ERROR
CONF
mkdir -p /root/infra/out

# sam-apply: Sam starts an apply that rewrites the meters' inventory file, and reads its plan for 60 seconds before
# deciding (the shared-state lab's Tests).
# OpenTofu holds the state lock the whole time it waits at "Enter a value:"; when no "yes" comes, it cancels.
cat > /usr/local/bin/sam-apply <<'SH'
#!/bin/bash
. /root/infra/secrets/dns.env
cd /root/infra/live || { echo "no code in /root/infra/live on ctl2 yet"; exit 1; }
echo "$(date +%T) Sam runs tofu apply -replace=module.meters.local_file.inventory and reads the plan for 60 seconds..."
timeout 70 bash -c 'sleep 60 | tofu apply -no-color -replace=module.meters.local_file.inventory' | grep --line-buffered -E 'Acquiring|lock|Plan:|No changes|Enter a value|cancel|Error' 
echo "$(date +%T) Sam closed the plan without typing yes: the lock is released."
SH
chmod +x /usr/local/bin/sam-apply
