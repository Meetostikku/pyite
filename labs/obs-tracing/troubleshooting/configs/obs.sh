# obs: the observability node, 192.168.9.10 on r1's LAN: the OpenTelemetry Collector (OTLP/HTTP on 4318, a tail
# sampler) and Jaeger (the trace store and its UI, port 16686). trace-table reads the shop's traces from Jaeger's API.
ip addr add 192.168.9.10/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace 192.168.0.0/16 via 192.168.9.1
ip route replace 10.0.0.0/8 via 192.168.9.1
mkdir -p /etc/otel /etc/jaeger /var/log/otel
mkdir -p /usr/local/bin
cat > /usr/local/bin/trace-table <<'EOF_TRACE_TABLE'
#!/opt/pyite/venv/bin/python
"""trace-table [--last N] [--rows R] [--minutes M]: the shop's newest N traces (default 20, of the last M minutes,
default 10) from
Jaeger's API (v3), the newest R of them (default 5) one row each: how long front took to answer (its SERVER span), how long its call to back took as front saw
it (its CLIENT span), how long back took as back saw it (back's SERVER span), and the difference between the
last two: time spent between the two services, on the network. Then the median of each column over all N."""
import json, sys, time, urllib.request
from datetime import datetime, timezone

args = sys.argv[1:]
opt = lambda name, default: int(args[args.index(name) + 1]) if name in args else default
last, rows, minutes = opt("--last", 20), opt("--rows", 5), opt("--minutes", 10)
now = time.time()
iso = lambda t: datetime.fromtimestamp(t, timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%fZ")
url = ("http://127.0.0.1:16686/api/v3/traces?query.service_name=front&query.num_traces=1000"
       f"&query.start_time_min={iso(now - minutes * 60)}&query.start_time_max={iso(now)}")
try:
    text = urllib.request.urlopen(url, timeout=20).read().decode()
except Exception as e:                      # Jaeger answers 404 when no trace matches
    text = getattr(e, "read", lambda: b"")().decode()
traces = {}
dec, pos = json.JSONDecoder(), 0
while pos < len(text):                      # the answer may be several JSON objects, one after another
    while pos < len(text) and text[pos].isspace():
        pos += 1
    if pos >= len(text):
        break
    obj, pos = dec.raw_decode(text, pos)
    for rs in (obj.get("result") or {}).get("resourceSpans", []):
        svc = next((a["value"]["stringValue"] for a in rs["resource"]["attributes"] if a["key"] == "service.name"), "?")
        for ss in rs.get("scopeSpans", []):
            for sp in ss.get("spans", []):
                ms = (int(sp["endTimeUnixNano"]) - int(sp["startTimeUnixNano"])) / 1e6
                t = traces.setdefault(sp["traceId"], {"start": int(sp["startTimeUnixNano"]), "error": False})
                t["start"] = min(t["start"], int(sp["startTimeUnixNano"]))
                kind = {1: "INTERNAL", 2: "SERVER", 3: "CLIENT"}.get(sp.get("kind"), "")
                t[f"{svc} {kind}"] = ms
                if (sp.get("status") or {}).get("code") == 2:
                    t["error"] = True
if not traces:
    print(f"no traces of front in the last {minutes} minutes")
    sys.exit(0)
traces = dict(sorted(traces.items(), key=lambda kv: kv[1]["start"])[-last:])
cols = ["front SERVER", "front CLIENT", "back SERVER"]
fmt = lambda v: f"{v:9.1f}" if v is not None else "        -"
print(f"{'trace':10} {'front':>9} {'call':>9} {'back':>9} {'network':>9}  status")
order = sorted(traces.items(), key=lambda kv: kv[1]["start"])
for tid, t in order[-rows:]:
    v = [t.get(c) for c in cols]
    net = v[1] - v[2] if v[1] is not None and v[2] is not None else None
    print(f"{tid[:8]:10} {fmt(v[0])} {fmt(v[1])} {fmt(v[2])} {fmt(net)}  {'ERROR' if t['error'] else 'ok'}")
med = lambda xs: sorted(xs)[len(xs) // 2] if xs else None
m = [med([t[c] for t in traces.values() if c in t]) for c in cols]
nets = [t["front CLIENT"] - t["back SERVER"] for t in traces.values() if "front CLIENT" in t and "back SERVER" in t]
print(f"{'median':10} {fmt(m[0])} {fmt(m[1])} {fmt(m[2])} {fmt(med(nets))}  "
      f"of the last {len(traces)} traces, {sum(t['error'] for t in traces.values())} with an error")
EOF_TRACE_TABLE
chmod 755 /usr/local/bin/trace-table
cat > /etc/otel/collector.yaml <<'YAML'
# The OpenTelemetry Collector on obs: spans in over OTLP/HTTP from front and back; a tail sampler keeps
# every failed order, every slow one, and one in ten of the rest; out over OTLP/gRPC to Jaeger on this node.
receivers:
  otlp:
    protocols:
      http:
        endpoint: 0.0.0.0:4318
processors:
  tail_sampling:
    decision_wait: 5s
    policies:
      - name: errors
        type: and
        and:
          and_sub_policy:
            - name: failed
              type: status_code
              status_code: {status_codes: [ERROR]}
            - name: slow-too
              type: latency
              latency: {threshold_ms: 200}
      - name: slow
        type: latency
        latency: {threshold_ms: 200}
      - name: one-in-ten
        type: probabilistic
        probabilistic: {sampling_percentage: 10}
exporters:
  otlp_grpc/jaeger:
    endpoint: 127.0.0.1:14317
    tls:
      insecure: true
service:
  pipelines:
    traces:
      receivers: [otlp]
      processors: [tail_sampling]
      exporters: [otlp_grpc/jaeger]
YAML
cat > /etc/jaeger/jaeger.yaml <<'YAML'
# Jaeger v2 on obs: spans in over OTLP/gRPC on 127.0.0.1:14317 (from the Collector), kept in memory,
# shown by the Jaeger UI and API on port 16686. Jaeger v2 is itself built on the Collector's framework.
service:
  extensions: [jaeger_storage, jaeger_query]
  pipelines:
    traces:
      receivers: [otlp]
      exporters: [jaeger_storage_exporter]
  telemetry:
    metrics:
      level: none
extensions:
  jaeger_query:
    storage:
      traces: memstore
  jaeger_storage:
    backends:
      memstore:
        memory:
          max_traces: 20000
receivers:
  otlp:
    protocols:
      grpc:
        endpoint: 127.0.0.1:14317
exporters:
  jaeger_storage_exporter:
    trace_storage: memstore
YAML
pidof jaeger >/dev/null || { nohup jaeger --config /etc/jaeger/jaeger.yaml > /var/log/otel/jaeger.log 2>&1 & }
pidof otelcol-k8s >/dev/null || { nohup otelcol-k8s --config /etc/otel/collector.yaml > /var/log/otel/collector.log 2>&1 & }
true
