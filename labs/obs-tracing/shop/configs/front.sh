# front: the shop's web front, 192.168.2.10 on r1's LAN. front.py (OpenTelemetry Python SDK) runs from the start,
# with the SDK turned off (OTEL_SDK_DISABLED=true) until the instrument step's Task 2.
ip addr add 192.168.2.10/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace 192.168.0.0/16 via 192.168.2.1
ip route replace 10.0.0.0/8 via 192.168.2.1
mkdir -p /opt/shop
cat > /opt/shop/shop.sh <<'EOF_SHOP_SH'
# shop start|stop|restart|status: this node's part of the shop (front or back, the node's name), run with the
# settings in /etc/shop.env. The OpenTelemetry SDK reads its OTEL_* variables there; front.py and back.py their SHOP_*.
svc=$(hostname)
pidf=/run/shop.pid
port=8080; [ "$svc" = back ] && port=8081
running() { [ -f $pidf ] && kill -0 "$(cat $pidf)" 2>/dev/null; }
case "${1:-status}" in
  start)
    if running; then echo "$svc: already running (process $(cat $pidf))"; exit 0; fi
    mkdir -p /var/log/shop
    ( set -a; . /etc/shop.env; set +a; exec /opt/pyite/venv/bin/python /opt/shop/$svc.py ) >>/var/log/shop/$svc.out 2>&1 &
    echo $! > $pidf
    i=0; while [ $i -lt 50 ] && ! ss -ltn | grep -q ":$port "; do sleep 0.2; i=$((i + 1)); done
    echo "$svc: started (process $(cat $pidf)) on port $port with:"
    grep -v '^#' /etc/shop.env ;;
  stop)
    if running; then kill "$(cat $pidf)"; sleep 0.5; fi
    rm -f $pidf; echo "$svc: stopped" ;;
  restart)
    sh /opt/shop/shop.sh stop; sh /opt/shop/shop.sh start ;;
  status)
    if running; then echo "$svc: running (process $(cat $pidf))"; else echo "$svc: not running"; fi
    grep -v '^#' /etc/shop.env ;;
esac
EOF_SHOP_SH
chmod 644 /opt/shop/shop.sh
mkdir -p /opt/shop
cat > /opt/shop/front.py <<'EOF_FRONT_PY'
# front: the shop's web front, on port 8080. GET /order asks the back end for stock, then answers the customer.
# Traces with the OpenTelemetry Python SDK; the SDK reads its settings from OTEL_* variables in /etc/shop.env.
import logging, os, random, socketserver, time, urllib.error, urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from opentelemetry import propagate, trace
from opentelemetry.exporter.otlp.proto.http.trace_exporter import OTLPSpanExporter
from opentelemetry.sdk.resources import Resource
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import BatchSpanProcessor
from opentelemetry.trace import SpanKind, Status, StatusCode
from prometheus_client import REGISTRY, Histogram
from prometheus_client.exposition import choose_encoder

BACK = os.environ.get("SHOP_BACK", "http://back:8081")
provider = TracerProvider(resource=Resource.create())        # service.name from OTEL_SERVICE_NAME, sampler from OTEL_TRACES_SAMPLER
provider.add_span_processor(BatchSpanProcessor(OTLPSpanExporter()))   # sends to OTEL_EXPORTER_OTLP_ENDPOINT/v1/traces
trace.set_tracer_provider(provider)
tracer = trace.get_tracer("shop.front")
LATENCY = Histogram("shop_order_duration_seconds", "Time to answer GET /order", ["code"],
                    buckets=[0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5])
logging.basicConfig(filename="/var/log/shop/front.log", level=logging.INFO, format="%(asctime)s %(message)s")


class Front(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/metrics":                   # for Prometheus; OpenMetrics (when asked for) carries exemplars
            encode, ctype = choose_encoder(self.headers.get("Accept", ""))
            body = encode(REGISTRY)
            self.send_response(200)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if not self.path.startswith("/order"):
            self.send_error(404)
            return
        start = time.monotonic()
        item = random.randint(1, 500)
        with tracer.start_as_current_span("GET /order", kind=SpanKind.SERVER) as span:
            span.set_attribute("http.request.method", "GET")
            span.set_attribute("shop.item", item)
            with tracer.start_as_current_span("GET /stock", kind=SpanKind.CLIENT) as call:
                headers = {}
                propagate.inject(headers)                 # adds traceparent: 00-<trace id>-<span id>-<flags>
                req = urllib.request.Request(f"{BACK}/stock?item={item}", headers=headers)
                try:
                    with urllib.request.urlopen(req, timeout=5) as r:
                        code = r.status
                except urllib.error.HTTPError as e:
                    code = e.code
                except OSError as e:
                    code = 502
                    call.record_exception(e)
                call.set_attribute("http.response.status_code", code)
                if code >= 500:
                    call.set_status(Status(StatusCode.ERROR))
            answer = 200 if code < 500 else 502          # back failed: front answers 502 Bad Gateway
            span.set_attribute("http.response.status_code", answer)
            if code >= 500:
                span.set_status(Status(StatusCode.ERROR))
            ctx = span.get_span_context()
        secs = time.monotonic() - start
        tid = format(ctx.trace_id, "032x")
        LATENCY.labels(code=str(answer)).observe(secs, exemplar={"trace_id": tid} if ctx.trace_flags.sampled else None)
        logging.info("order item=%d code=%d ms=%.1f sampled=%d trace_id=%s span_id=%s", item, answer, secs * 1000,
                     ctx.trace_flags.sampled, tid, format(ctx.span_id, "016x"))
        body = f"order item={item} code={answer} trace_id={tid}\n".encode()
        self.send_response(answer)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


class Server(ThreadingHTTPServer):
    def server_bind(self):                        # skip http.server's reverse DNS lookup of 0.0.0.0
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = "front", 8080


Server(("0.0.0.0", 8080), Front).serve_forever()
EOF_FRONT_PY
chmod 644 /opt/shop/front.py
printf '#!/bin/sh\nexec sh /opt/shop/shop.sh "$@"\n' > /usr/local/bin/shop && chmod 755 /usr/local/bin/shop
cat > /etc/shop.env <<'ENV'
# front's settings, read when it starts (shop restart after a change)
OTEL_SERVICE_NAME=front
OTEL_SDK_DISABLED=true
OTEL_EXPORTER_OTLP_ENDPOINT=http://obs:4318
SHOP_BACK=http://back:8081
ENV
shop start >/dev/null
true
