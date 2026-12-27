# Task 3: a test warning and a test critical alert, each ending by itself in 90 s
set -eu; set -o pipefail 2>/dev/null || true
echo "solution: route task3, is Alertmanager running?"; curl --max-time 20 --retry 3 -sf http://127.0.0.1:9093/-/ready >/dev/null || { echo "solution: Alertmanager does not answer on :9093"; exit 1; }
end=$(date -u -d @$(( $(date +%s) + 90 )) +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r $(( $(date +%s) + 90 )) +%Y-%m-%dT%H:%M:%SZ)
amtool alert add alertname=RouteTestWarning severity=warning service=shop --end="$end" --annotation='summary="route test: a warning"'
amtool alert add alertname=RouteTestCritical severity=critical service=shop --end="$end" --annotation='summary="route test: a critical alert"'
