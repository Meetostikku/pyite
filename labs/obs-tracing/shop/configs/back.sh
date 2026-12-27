# back: the shop's back end, 192.168.3.10 on r2's LAN. back.py (OpenTelemetry Python SDK) runs from the start,
# with the SDK turned off (OTEL_SDK_DISABLED=true) until the instrument step's Task 2.
ip addr add 192.168.3.10/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace 192.168.0.0/16 via 192.168.3.1
ip route replace 10.0.0.0/8 via 192.168.3.1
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
cat > /opt/shop/back.py <<'EOF_BACK_PY'
# back: the shop's back end, on port 8081. GET /stock looks an item up and reserves it.
# SHOP_WORK_MS is how long the lookup takes; SHOP_ERROR_PCT is the share of lookups that fail (both in /etc/shop.env).
import logging, os, random, socketserver, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from opentelemetry import propagate, trace
from opentelemetry.exporter.otlp.proto.http.trace_exporter import OTLPSpanExporter
from opentelemetry.sdk.resources import Resource
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import BatchSpanProcessor
from opentelemetry.trace import SpanKind, Status, StatusCode

WORK = float(os.environ.get("SHOP_WORK_MS", "5")) / 1000
ERRORS = float(os.environ.get("SHOP_ERROR_PCT", "0"))
provider = TracerProvider(resource=Resource.create())
provider.add_span_processor(BatchSpanProcessor(OTLPSpanExporter()))
trace.set_tracer_provider(provider)
tracer = trace.get_tracer("shop.back")
logging.basicConfig(filename="/var/log/shop/back.log", level=logging.INFO, format="%(asctime)s %(message)s")


class Back(BaseHTTPRequestHandler):
    def do_GET(self):
        parent = propagate.extract(self.headers)              # reads traceparent: this span joins the caller's trace
        with tracer.start_as_current_span("GET /stock", context=parent, kind=SpanKind.SERVER) as span:
            with tracer.start_as_current_span("reserve stock"):
                time.sleep(WORK * random.uniform(0.8, 1.2))
            code = 500 if random.uniform(0, 100) < ERRORS else 200
            span.set_attribute("http.response.status_code", code)
            if code == 500:
                span.set_status(Status(StatusCode.ERROR, "stock lookup failed"))
            ctx = span.get_span_context()
        logging.info("stock code=%d trace_id=%s span_id=%s", code, format(ctx.trace_id, "032x"), format(ctx.span_id, "016x"))
        self.send_response(code)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def log_message(self, *args):
        pass


class Server(ThreadingHTTPServer):
    def server_bind(self):                        # skip http.server's reverse DNS lookup of 0.0.0.0
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = "back", 8081


Server(("0.0.0.0", 8081), Back).serve_forever()
EOF_BACK_PY
chmod 644 /opt/shop/back.py
printf '#!/bin/sh\nexec sh /opt/shop/shop.sh "$@"\n' > /usr/local/bin/shop && chmod 755 /usr/local/bin/shop
cat > /etc/shop.env <<'ENV'
# back's settings, read when it starts (shop restart after a change)
OTEL_SERVICE_NAME=back
OTEL_SDK_DISABLED=true
OTEL_EXPORTER_OTLP_ENDPOINT=http://obs:4318
SHOP_WORK_MS=5
SHOP_ERROR_PCT=0
ENV
shop start >/dev/null
true
