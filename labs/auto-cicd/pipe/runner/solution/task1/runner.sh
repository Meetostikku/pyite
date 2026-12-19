# Task 1: register the runner with netops (a registration token from Gitea's API), then start it as a service
if [ ! -s /var/lib/gitea-runner/.runner ]; then
  for i in $(seq 60); do
    TOKEN=$(curl -sf -u sam:sam-lab-pw1 -X POST http://git:3000/api/v1/orgs/netops/actions/runners/registration-token | jq -r '.token // empty')
    [ -n "$TOKEN" ] && break; sleep 2
  done
  runuser -u ci -- gitea-runner -c /etc/gitea-runner/config.yaml register --no-interactive \
    --instance http://git:3000 --token "$TOKEN" --name runner
fi
systemctl enable --now gitea-runner
