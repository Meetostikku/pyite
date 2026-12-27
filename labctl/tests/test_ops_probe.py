"""ops-probe (images/host/ops-probe), the customer's view of the shop in the IT operations labs: settings,
one round against a real local HTTP server (up, wrong status, refused), the any-group, metrics and the log."""
import http.server
import importlib.machinery
import importlib.util
import io
import json
import socket
import threading
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[2]
_loader = importlib.machinery.SourceFileLoader("ops_probe", str(REPO / "images/host/ops-probe"))
_spec = importlib.util.spec_from_loader("ops_probe", _loader)
op = importlib.util.module_from_spec(_spec)
_loader.exec_module(op)


@pytest.fixture
def web():
    class H(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            code = 200 if self.path == "/healthz" else 503
            self.send_response(code)
            self.send_header("Content-Length", "2")
            self.end_headers()
            self.wfile.write(b"ok")

        def log_message(self, *a):
            pass
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    yield f"http://127.0.0.1:{srv.server_address[1]}"
    srv.shutdown()


def closed_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


def settings(argv):
    return op.load_settings(op.parse_args(argv))


def test_round_metrics_and_log(web):
    dead = f"http://127.0.0.1:{closed_port()}/healthz"
    s = settings(["--target", f"web1={web}/healthz", "--target", f"web2={dead}", "--target", f"bad={web}/x",
                  "--any", "shop=web1,web2", "--any", "down=web2,bad", "--label", "customer=cust1"])
    st = op.State(s)
    log = io.StringIO()
    import concurrent.futures
    with concurrent.futures.ThreadPoolExecutor(3) as pool:
        recs = op.run_round(st, pool, 1798135323.0, log, "cust1")
        op.run_round(st, pool, 1798135324.0, log, "cust1")
    by = {r["target"]: r for r in recs}
    assert by["web1"]["ok"] and by["web1"]["status"] == 200 and by["web1"]["error"] is None
    assert not by["web2"]["ok"] and by["web2"]["error"] == "refused" and by["web2"]["status"] == 0
    assert not by["bad"]["ok"] and by["bad"]["status"] == 503 and by["bad"]["error"] == "status"
    assert by["shop"] == {"ts": "2026-12-24T18:02:03.000Z", "node": "cust1", "target": "shop", "kind": "any",
                          "members": ["web1", "web2"], "ok": True, "up": ["web1"], "ms": None}
    assert not by["down"]["ok"]
    lines = [json.loads(x) for x in log.getvalue().splitlines()]
    assert len(lines) == 10 and lines[5]["ts"] == "2026-12-24T18:02:04.000Z"
    m = st.metrics()
    assert 'ops_probe_success{customer="cust1",target="web1"} 1' in m
    assert 'ops_probe_success{customer="cust1",target="shop"} 1' in m
    assert 'ops_probe_failures_total{customer="cust1",target="web2"} 2' in m
    assert 'ops_probe_probes_total{customer="cust1",target="down"} 2' in m
    assert 'ops_probe_http_status{customer="cust1",target="bad"} 503' in m
    assert 'ops_probe_info{customer="cust1",target="shop",url="",kind="any"} 1' in m
    assert "ops_probe_duration_seconds{" in m and "# TYPE ops_probe_failures_total counter" in m


def test_timeout_is_classified():
    srv = socket.socket()
    srv.bind(("127.0.0.1", 0))
    srv.listen(1)           # accepts the connection, never answers
    try:
        ok, status, dt, err = op.probe(f"http://127.0.0.1:{srv.getsockname()[1]}/", 0.2, 200)
        assert (ok, status, err) == (False, 0, "timeout") and dt == 0.2
    finally:
        srv.close()


def test_config_file_and_flags(tmp_path):
    cfg = tmp_path / "probe.yaml"
    cfg.write_text("interval: 2\ntimeout: 1\ntargets: {web1: 'http://198.51.100.10/healthz', "
                   "web2: 'http://198.51.100.74/healthz'}\nany: {shop: [web1, web2]}\nlabels: {customer: cust2}\n")
    s = settings(["--config", str(cfg), "--interval", "1", "--timeout", "0.5"])
    assert s["interval"] == 1 and s["timeout"] == 0.5 and s["any"] == {"shop": ["web1", "web2"]}
    assert s["labels"] == {"customer": "cust2"}


@pytest.mark.parametrize("argv, msg", [
    ([], "no targets"),
    (["--target", "web1"], "NAME=VALUE"),
    (["--target", "web1=ftp://x/"], "not an http"),
    (["--target", "web1=http://x/", "--any", "shop=web1,web9"], "unknown members"),
    (["--target", "web1=http://x/", "--timeout", "2"], "timeout"),
    (["--target", "web1=http://x/", "--label", "target=x"], "label"),
])
def test_bad_settings(argv, msg):
    with pytest.raises(ValueError, match=msg):
        settings(argv)


def test_check_flag(capsys):
    assert op.main(["--target", "web1=http://198.51.100.10/healthz", "--check"]) == 0
    assert "ok, 1 targets" in capsys.readouterr().out
    assert op.main(["--check"]) == 2
