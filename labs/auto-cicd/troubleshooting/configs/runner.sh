#!/bin/bash
# runner: the machine that runs the pipeline's jobs. The Gitea runner (gitea-runner 6.2.1, the program once called
# act_runner) is in the image; this script gives runner its address on the management LAN, an account for the
# jobs, the runner's configuration and a systemd unit, then registers the runner with netops once Gitea is up and
# starts it.
ip addr add 192.168.0.30/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up   # the same MTU as sw1, or full-size packets are lost on the bridge
ip -6 route del default dev eth0 2>/dev/null

# ci: the account the runner, and so every job, runs as. Host mode has no container around a job: a job can do
# whatever this account can, so it is not root.
id ci >/dev/null 2>&1 || useradd --system --create-home --home-dir /var/lib/gitea-runner --shell /bin/bash ci
mkdir -p /etc/gitea-runner
# Every key is explained in `gitea-runner config generate`, the runner's own commented list of options.
cat > /etc/gitea-runner/config.yaml <<'YAML'
log:
  level: info
runner:
  # where `register` keeps the runner's identity (its UUID and its own token), read by `daemon`
  file: /var/lib/gitea-runner/.runner
  # one job at a time
  capacity: 1
  # ask Gitea for a job every 2 seconds
  fetch_interval: 2s
  fetch_interval_max: 2s
  # the jobs here have run: steps only; never download Node.js (it is what JavaScript actions run on)
  node_download: false
  # what this runner offers: jobs with runs-on: pyite run here, in host mode (straight on this machine, no
  # container)
  labels:
    - "pyite:host"
cache:
  # no cache server: nothing here uses actions/cache
  enabled: false
host:
  # each job gets a fresh directory under this one
  workdir_parent: /var/lib/gitea-runner/work
YAML
chown -R ci:ci /var/lib/gitea-runner
chmod 644 /etc/gitea-runner/config.yaml

# The runner as a service: without /var/lib/gitea-runner/.runner (written by register) it doesn't start.
cat > /etc/systemd/system/gitea-runner.service <<'UNIT'
[Unit]
Description=Gitea runner (host mode) for netops
After=network-online.target
ConditionPathExists=/var/lib/gitea-runner/.runner
[Service]
User=ci
WorkingDirectory=/var/lib/gitea-runner
# the tools the jobs use: python3 with PyYAML and Jinja2 (/opt/pyite/venv), git, curl, jq, yamllint
Environment=PATH=/opt/pyite/venv/bin:/usr/local/bin:/usr/bin:/bin
Environment=HOME=/var/lib/gitea-runner
ExecStart=/usr/local/bin/gitea-runner -c /etc/gitea-runner/config.yaml daemon
Restart=always
RestartSec=5
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload

# Registered with the organization netops as the team did in cicd-pipe-runner: a registration token from Gitea's
# API (sam is an owner), register as ci, then the service. In the background, so the lab doesn't wait for Gitea.
(
  for i in $(seq 240); do
    TOKEN=$(curl -sf -u sam:sam-lab-pw1 -X POST http://git:3000/api/v1/orgs/netops/actions/runners/registration-token 2>/dev/null | jq -r '.token // empty')
    [ -n "$TOKEN" ] && break; sleep 2
  done
  [ -s /var/lib/gitea-runner/.runner ] || runuser -u ci -- gitea-runner -c /etc/gitea-runner/config.yaml register \
    --no-interactive --instance http://git:3000 --token "$TOKEN" --name runner
  systemctl enable --now gitea-runner
) >/var/log/runner-setup.log 2>&1 &
