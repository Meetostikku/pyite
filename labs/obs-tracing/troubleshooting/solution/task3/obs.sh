# The errors policy was an `and` of "failed" and "slower than 200 ms": it kept only failed orders that were also slow.
# Make it a status_code policy of its own, check the file, and restart the Collector.
python3 - <<'PY'
p = "/etc/otel/collector.yaml"; s = open(p).read()
a = s.index("      - name: errors\n"); b = s.index("      - name: slow\n")
s = s[:a] + "      - name: errors\n        type: status_code\n        status_code: {status_codes: [ERROR]}\n" + s[b:]
open(p, "w").write(s)
PY
otelcol-k8s validate --config /etc/otel/collector.yaml && echo "configuration valid"
kill $(pidof otelcol-k8s) 2>/dev/null; sleep 1
nohup otelcol-k8s --config /etc/otel/collector.yaml > /var/log/otel/collector.log 2>&1 &
sleep 3; ss -ltn | grep -q ':4318 ' && echo "Collector listening on 4318"
