"""Pre-rendered Play narration (ICD §6.5, scripts/dev/narrate.py): the UI's route serves a lab's manifest
and its hash-named clips only, and the pronunciation pass reads network words the way people say them."""
import importlib.util
import io
import json
from pathlib import Path
from types import SimpleNamespace

import pytest

from pyite import core, ui_server

REPO = Path(__file__).resolve().parents[2]


@pytest.fixture
def narr(tmp_path, monkeypatch):
    monkeypatch.setattr(core, "RUN_DIR", tmp_path)
    monkeypatch.setattr(core, "find_lab", lambda ref: SimpleNamespace(id=ref))
    d = tmp_path / "narration" / "lab-a"
    d.mkdir(parents=True)
    (d / "narration.json").write_text(json.dumps({"engine": "kokoro", "clips": {"Hi.": {"file": "0123456789abcdef.mp3"}}}))
    (d / "0123456789abcdef.mp3").write_bytes(b"ID3 fake")
    (d / "notes.txt").write_text("not a clip")
    (tmp_path / "secret.mp3").write_bytes(b"outside")
    return d


def _get(monkeypatch, path):
    h = ui_server.Handler.__new__(ui_server.Handler)
    h.path, h.headers, h.wfile = path, {"Host": "localhost:8080"}, io.BytesIO()
    sent = {"headers": {}}
    h.send_response = lambda code: sent.__setitem__("status", code)
    h.send_header = lambda k, v: sent["headers"].setdefault(k, []).append(v)
    monkeypatch.setattr(ui_server.BaseHTTPRequestHandler, "end_headers", lambda self: None)
    h._route("GET")
    return sent, h.wfile.getvalue()


def test_manifest_and_clip(narr, monkeypatch):
    sent, body = _get(monkeypatch, "/api/labs/lab-a/narration")
    assert sent["status"] == 200 and json.loads(body)["clips"]["Hi."]["file"] == "0123456789abcdef.mp3"
    sent, body = _get(monkeypatch, "/api/labs/lab-a/narration/0123456789abcdef.mp3")
    assert sent["status"] == 200 and body == b"ID3 fake" and sent["headers"]["Content-Type"] == ["audio/mpeg"]


def test_no_narration_is_empty(narr, monkeypatch):
    sent, body = _get(monkeypatch, "/api/labs/lab-b/narration")
    assert sent["status"] == 200 and json.loads(body) == {}


@pytest.mark.parametrize("name", ["notes.txt", "..%2fsecret.mp3", "0123456789ABCDEF.mp3", "narration.json", "x.mp3"])
def test_only_clips_served(narr, monkeypatch, name):
    sent, _ = _get(monkeypatch, f"/api/labs/lab-a/narration/{name}")
    assert sent["status"] == 404


def _narrate():
    spec = importlib.util.spec_from_file_location("narrate", REPO / "scripts/dev/narrate.py")
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


@pytest.mark.parametrize("text, said", [
    ("10.255.0.4", "ten dot two fifty-five dot zero dot four"),
    ("10.0.10.0/24", "ten dot zero dot ten dot zero slash twenty-four"),
    ("192.168.101.1", "one ninety-two dot one sixty-eight dot one oh one dot one"),
    ("01:00:5e:00:00:05", "zero one, zero zero, five E, zero zero, zero zero, zero five"),
    ("RFC 2328 §10.5.", "R F C twenty-three twenty-eight section 10 point 5."),
    ("`show ip ospf neighbor` on r2", "show I P O S P F neighbor on R 2"),
    ("OSPFv2 on the LAN", "O S P F version 2 on the lan"),
    ("Hello 10 s", "Hello 10 seconds"),
    # plurals and possessives: the acronym as said, then a plain s, never a spelled S (user, Dec 19)
    ("ID", "I D"),
    ("Neighbor IDs", "Neighbor I D's"),
    ("the ID's value", "the I D's value"),
    ("the IDs' order", "the I D's order"),
    ("two LSAs", "two L S eigh's"),
    ("one Network-LSA per LAN", "one Network L S eigh per lan"),
    ("the ABR and the ASBR", "the eigh B R and the eigh S B R"),
    ("the ACLs", "the eigh C L's"),
    ("both MACs", "both macs"),
    ("VLANs", "vee-lans"),
    # dotted network tokens say "dot", real decimals and sections keep "point" (user, Dec 21)
    ("10.0.12", "ten dot zero dot twelve"),
    ("the 10.0.12 prefix", "the ten dot zero dot twelve prefix"),
    ("the 10.1 network", "the ten dot one network"),
    ("prefix 10.1", "prefix ten dot one"),
    ("10.1/16", "ten dot one slash sixteen"),
    ("192.168.1.x", "one ninety-two dot one sixty-eight dot one dot x"),
    ("10.0.x.y", "ten dot zero dot x dot y"),
    ("eth1.10", "eth 1 dot 10"),
    ("e1-1.10", "E 1 dash 1 dot 10"),
    ("on ethernet-1/2.0 now", "on ethernet 1 slash 2 dot 0 now"),
    ("ge-0/0/1.100", "ge 0 slash 0 slash 1 dot 100"),
    ("Gi0/1.20", "Gi 0 slash 1 dot 20"),
    ("area 0.0.0.0", "area zero dot zero dot zero dot zero"),
    ("aabb.cc00.0100", "A A B B dot C C zero zero dot zero one zero zero"),
    ("1.3.6.1.2.1", "1 dot 3 dot 6 dot 1 dot 2 dot 1"),
    ("the loopback system0.0", "the loopback system 0 dot 0"),
    ("irb0.10 and vxlan1.500", "I R B 0 dot 10 and vxlan 1 dot 500"),
    ("lo0.0 and lag1.20", "L O 0 dot 0 and lag 1 dot 20"),
    ("r1.00-00", "R 1 dot zero zero dash zero zero"),
    ("pe1 and ce1, not p1", "P E 1 and C E 1, not p1"),   # #1447
    ("inet.0 and inet6.0", "inet dot 0 and inet6 dot 0"),
    ("SR Linux v25.10.1", "S R Linux v25.10.1"),
    ("2.5 ms", "2.5 milliseconds"),
    ("version 1.5", "version 1.5"),
    ("FRR 10.4", "F R R 10.4"),
    ("12.5 megabytes", "12.5 megabytes"),
    ("RFC 2328 §10.6", "R F C twenty-three twenty-eight section 10 point 6"),
    # IEEE 802 standards as engineers say them (#1378)
    ("a 4-byte 802.1Q tag", "a 4-byte eight oh two dot one Q tag"),
    ("IEEE 802.1D spanning tree", "I triple E eight oh two dot one D spanning tree"),
    ("802.3ad and 802.11", "eight oh two dot three eigh D and eight oh two dot eleven"),
    ("802.1X.", "eight oh two dot one X."),
    ("run `bridge vlan show`", "run bridge vee-lan show"),
    # domain names say "dot" (#1384); a sentence's own full stop stays
    ("ask ns1.pyite.lab first", "ask ns1 dot pyite dot lab first"),
    ("It resolves www.pyite.lab.", "It resolves www dot pyite dot lab."),
    ("the zone 10.in-addr.arpa", "the zone 10 dot in-addr dot arpa"),
    ("see rfc-editor.org", "see rfc-editor dot org"),
    ("edit lab.yaml", "edit lab.yaml"),
    ("to 198.18.115.x.", "to one ninety-eight dot eighteen dot one fifteen dot x."),   # a partial address ends a sentence
    ("Two tier-1s, every 30 s", "Two tier-1s, every 30 seconds"),
    # glossary acronyms said as words (#1409)
    ("RADIUS servers and TACACS+ logins", "radius servers and tack ax plus logins"),
    ("TACACS plus was built for device logins", "tack ax plus was built for device logins"),
    ("YANG models", "yang models"),
    ("CUBIC backs off less", "cubic backs off less"),
    ("hosts use SLAAC", "hosts use slack"),
    ("a CNAME record", "a see name record"),
    ("RADIUS's weak spot", "radius's weak spot"),
    ("two LANs", "two lans"),
    # TCP flags and states (#1415)
    ("a SYN, then a SYN-ACK, then an ACK", "a sin, then a sin ack, then an ack"),
    ("FIN-WAIT-1 and TIME-WAIT", "fin wait one and time wait"),
    ("three duplicate ACKs and a SACK block", "three duplicate acks and a sack block"),
    ("an RST ends it", "an R S T ends it"),
])
def test_pronunciation(text, said):
    assert _narrate().spoken(text) == said


def test_native_kokoro_checks_the_images_pinned_model_files():
    """The native run copies the model out of the pyite/tts image: its sha256s come from the Dockerfile's pins."""
    sums = _narrate().model_sums()
    assert set(sums) == {"kokoro-v1.0.onnx", "voices-v1.0.bin"}
    assert all(len(v) == 64 and int(v, 16) >= 0 for v in sums.values())


def test_native_kokoro_uses_the_images_exact_pins():
    lock = (REPO / "scripts/dev/tts/requirements.lock").read_text()
    pins = [l for l in lock.splitlines() if "==" in l and not l.startswith("#")]
    assert any(p.startswith("kokoro-onnx==") for p in pins) and any(p.startswith("onnxruntime==") for p in pins)
    assert all(">=" not in p and "~=" not in p for p in pins)


def test_native_render_refuses_without_setup(tmp_path, monkeypatch):
    n = _narrate()
    monkeypatch.setattr(n, "NATIVE", tmp_path / "none")
    with pytest.raises(SystemExit, match="native-setup"):
        n.render([{"text": "Hi.", "voice": "am_michael", "speed": 1.0, "name": "x.mp3"}], str(tmp_path / "out"), native=True)
