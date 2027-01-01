"""The OTLP relay for Claude Code's metrics (infra/ci-obs/mac/otlp-relay.py): identity attributes go, all else stays."""
import importlib.util
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("ci_obs_otlp_relay", ROOT / "infra" / "ci-obs" / "mac" / "otlp-relay.py")
relay = importlib.util.module_from_spec(spec)
spec.loader.exec_module(relay)
ld, v = relay.ld, relay.enc_varint


def kv(k, s): return ld(1, k.encode()) + ld(2, ld(1, s.encode()))       # KeyValue{key, AnyValue{string_value}}
def attrs(f, pairs): return b"".join(ld(f, kv(k, s)) for k, s in pairs)
def double(f, x): import struct; return v(f << 3 | 1) + struct.pack("<d", x)


IDENT = [("user.email", "someone@example.com"), ("organization.id", "7a4e-org"), ("user.id", "abc123"),
         ("process.owner", "someone"), ("user.account_uuid", "u-1"), ("x.contact", "a.b@example.org")]
KEEP = [("model", "claude-opus-5-5"), ("query_source", "subagent"), ("type", "input")]


def request():
    point = attrs(7, IDENT + KEEP) + v(3 << 3 | 1) + b"\x00" * 8 + double(4, 42.0)      # NumberDataPoint
    hpoint = attrs(9, IDENT + KEEP) + v(4 << 3 | 0) + v(3)                               # HistogramDataPoint
    metric = ld(1, b"claude_code.token.usage") + ld(7, ld(1, point) + v(2 << 3) + v(2)) # Sum
    hmetric = ld(1, b"some.histogram") + ld(9, ld(1, hpoint))
    scope = ld(1, ld(1, b"com.anthropic.claude_code") + attrs(3, IDENT))
    sm = scope + ld(2, metric) + ld(2, hmetric)
    resource = ld(1, attrs(1, IDENT + [("service.name", "claude-code"), ("os.type", "darwin")]))
    return ld(1, resource + ld(2, sm))


def keys(b, schema=None, out=None):
    """Every attribute key left in the message."""
    out = [] if out is None else out; schema = schema or relay.REQUEST
    for f, wt, raw, p in relay.fields(b):
        k = schema.get(f) if wt == 2 else None
        if k == "KV": out += [p2.decode() for f2, _, _, p2 in relay.fields(p) if f2 == 1]
        elif k: keys(p, relay.SCHEMA[k], out)
    return out


def test_identity_attributes_go_everywhere_and_the_rest_stays():
    left = keys(relay.strip_protobuf(request()))
    assert not {k for k, _ in IDENT} & set(left)
    assert left.count("model") == 2 and left.count("query_source") == 2 and "service.name" in left and "os.type" in left


def test_values_and_names_are_kept_byte_for_byte():
    out = relay.strip_protobuf(request())
    assert b"claude_code.token.usage" in out and b"claude-opus-5-5" in out and b"someone@example.com" not in out
    assert relay.strip_protobuf(out) == out                     # nothing left to strip: unchanged


def test_json_requests_are_stripped_too():
    d = {"resourceMetrics": [{"resource": {"attributes": [{"key": "user.email", "value": {"stringValue": "a@b.co"}},
                                                        {"key": "service.name", "value": {"stringValue": "claude-code"}}]},
                              "scopeMetrics": [{"metrics": [{"name": "x", "sum": {"dataPoints": [{"attributes": [
                                  {"key": "organization.id", "value": {"stringValue": "o"}},
                                  {"key": "model", "value": {"stringValue": "m"}}], "asDouble": 1}]}}]}]}]}
    out = json.loads(relay.strip_json(json.dumps(d).encode()))
    assert [a["key"] for a in out["resourceMetrics"][0]["resource"]["attributes"]] == ["service.name"]
    pt = out["resourceMetrics"][0]["scopeMetrics"][0]["metrics"][0]["sum"]["dataPoints"][0]
    assert [a["key"] for a in pt["attributes"]] == ["model"]


def test_a_broken_message_is_refused_not_passed_on():
    try: relay.strip_protobuf(request()[:-5])
    except (ValueError, IndexError): return
    raise AssertionError("should not parse")


def test_a_session_id_becomes_a_keyed_hash_never_the_id_itself():
    sid = "3f2b9c1e-aaaa-bbbb-cccc-1234567890ab"
    out = relay.strip_protobuf(ld(1, ld(1, attrs(1, [("session.id", sid), ("service.name", "claude-code")]))))
    left = keys(out)
    assert "session.id" not in left and "process.instance" in left and sid.encode() not in out
    assert relay.instance_of(sid.encode()).encode() in out and len(relay.instance_of(sid.encode())) == 12
    assert relay.strip_protobuf(ld(1, ld(1, attrs(1, [("session.id", sid)])))) == relay.strip_protobuf(ld(1, ld(1, attrs(1, [("session.id", sid)]))))
