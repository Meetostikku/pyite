"""pyite-pager (images/host/pyite-pager), the IT operations labs' pager: rotation by clock time, one page per
Alertmanager notification, escalation while unacknowledged, acknowledgement, notes, marks, and the log folded
back into the same pages after a restart. ntfy is replaced by a list that records what would be sent."""
import datetime
import importlib.machinery
import importlib.util
import json
import threading
import urllib.request
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[2]
_loader = importlib.machinery.SourceFileLoader("pyite_pager", str(REPO / "images/host/pyite-pager"))
_spec = importlib.util.spec_from_loader("pyite_pager", _loader)
pp = importlib.util.module_from_spec(_spec)
_loader.exec_module(pp)

UTC = datetime.timezone.utc

BASE = {
    "public_url": "http://192.168.0.12:9095",
    "people": {"you": {"topic": "page-you"}, "jo": {"topic": "page-jo"}, "lee": {"topic": "page-lee"}},
    "rotation": {"cycle": {"minutes": 5, "people": ["you", "jo"]}},
    "escalation": [{"after": 120, "to": "jo"}, {"after": 240, "to": "lee"}],
}


class Clock:
    def __init__(self, t):
        self.t = t

    def __call__(self):
        return self.t

    def add(self, s):
        self.t += datetime.timedelta(seconds=s)


def make(conf=None, t=datetime.datetime(2026, 12, 24, 18, 1, 0, tzinfo=UTC), events=(), log=None):
    cfg = pp.load_config({**BASE, **(conf or {})})
    sent = []
    clock = Clock(t)
    p = pp.Pager(cfg, lambda body: (sent.append(body), (True, None))[1], clock=clock, events=events, logf=log)
    return p, sent, clock


def am(status="firing", alerts=None, group="{}:{alertname=\"ShopDown\"}", receiver="pager"):
    alerts = alerts if alerts is not None else [alert("ShopDown", "fp1")]
    return {"version": "4", "status": status, "receiver": receiver, "groupKey": group, "alerts": alerts}


def alert(name, fp, status="firing", severity="critical", summary=None):
    return {"status": status, "labels": {"alertname": name, "severity": severity, "service": "shop"},
            "annotations": {"summary": summary or f"{name} summary"}, "fingerprint": fp,
            "startsAt": "2026-12-24T18:00:30Z"}


# -------------------------------------------------------------- rotation

def test_cycle_rotation_by_clock():
    cfg = pp.load_config(BASE)
    at = lambda h, m: datetime.datetime(2026, 12, 24, h, m, 30, tzinfo=UTC)  # noqa: E731
    assert pp.oncall(cfg, at(0, 1))[0] == "you"
    assert pp.oncall(cfg, at(0, 6))[0] == "jo"
    who, until, nxt = pp.oncall(cfg, at(18, 7))
    assert (who, nxt) == ("jo", "you") and until == datetime.datetime(2026, 12, 24, 18, 10, tzinfo=UTC)


def test_shifts_wrap_midnight_and_timezone():
    cfg = pp.load_config({**BASE, "timezone": "America/Los_Angeles", "rotation": {"shifts": [
        {"who": "you", "from": "08:00", "to": "20:00"}, {"who": "jo", "from": "20:00", "to": "08:00"}]}})
    # 18:00 UTC is 10:00 in Los Angeles (PST, UTC-8)
    who, until, nxt = pp.oncall(cfg, datetime.datetime(2026, 12, 24, 18, 0, tzinfo=UTC))
    assert who == "you" and nxt == "jo" and until == datetime.datetime(2026, 12, 25, 4, 0, tzinfo=UTC)
    assert pp.oncall(cfg, datetime.datetime(2026, 12, 25, 6, 0, tzinfo=UTC))[0] == "jo"   # 22:00 local


def test_shifts_gap_uses_fallback():
    cfg = pp.load_config({**BASE, "rotation": {"shifts": [{"who": "you", "from": "09:00", "to": "10:00"}],
                                               "fallback": "lee"}})
    assert pp.oncall(cfg, datetime.datetime(2026, 12, 24, 11, 0, tzinfo=UTC))[0] == "lee"


@pytest.mark.parametrize("bad, msg", [
    ({"rotation": {}}, "exactly one"),
    ({"rotation": {"cycle": {"minutes": 5, "people": ["bob"]}}}, "names from people"),
    ({"escalation": [{"after": 60, "to": "jo"}, {"after": 30, "to": "lee"}]}, "more than the step before"),
    ({"timezone": "Mars/Olympus"}, "timezone"),
    ({"rotation": {"shifts": [{"who": "you", "from": "8:00", "to": "20:00"}]}}, "HH:MM"),
    ({"people": {"you": {"topic": "has space"}}}, "topic"),
    ({"bogus": 1}, "unknown keys"),
])
def test_config_errors(bad, msg):
    with pytest.raises(pp.ConfigError, match=msg):
        pp.load_config({**BASE, **bad})


# -------------------------------------------------------------- pages, escalation, ack

def test_one_page_per_notification_to_primary_with_ack_button():
    p, sent, _ = make()
    assert p.webhook(am(alerts=[alert("ShopDown", "fp1"), alert("ShopSlow", "fp2", severity="warning")])) == ["P0001"]
    assert len(sent) == 1
    b = sent[0]
    assert b["topic"] == "page-you" and b["priority"] == 5
    assert b["title"] == "[P0001] critical: ShopDown +1 more"
    assert b["actions"][0]["url"] == "http://192.168.0.12:9095/api/pages/P0001/ack?by=you&via=ntfy"
    page = p.list()[0]
    assert page["fingerprints"] == ["fp1", "fp2"] and page["severity"] == "critical" and page["open"]


def test_to_query_overrides_rotation():
    p, sent, _ = make()
    p.webhook(am(), to="lee")
    assert sent[0]["topic"] == "page-lee" and p.list()[0]["primary"] == "lee"


def test_escalation_steps_then_stop_at_ack():
    p, sent, clock = make()
    p.webhook(am())
    clock.add(119)
    p.tick()
    assert len(sent) == 1
    clock.add(1)
    p.tick()
    assert [s["topic"] for s in sent] == ["page-you", "page-jo"] and "escalated: jo, step 1" in sent[1]["message"]
    p.ack("P0001", "jo", note="on it")
    clock.add(500)
    p.tick()
    assert len(sent) == 2
    page = p.list()[0]
    assert page["escalated"] and page["acked_by"] == "jo" and page["to"] == ["you", "jo"]
    assert page["notes"][0]["text"] == "on it" and not page["open"]


def test_escalation_skips_someone_already_paged():
    p, sent, clock = make()
    clock.add(300)                      # 18:06: jo is on call
    p.webhook(am())
    clock.add(240)
    p.tick()
    assert [s["topic"] for s in sent] == ["page-jo", "page-lee"]
    esc = [e for e in p.events if e["event"] == "escalate"]
    assert [(e["step"], e["skipped"]) for e in esc] == [(1, True), (2, False)]


def test_second_ack_is_refused_and_unknown_page_404():
    p, _, _ = make()
    p.webhook(am())
    p.ack("P0001", "you")
    with pytest.raises(pp.ApiError) as e:
        p.ack("P0001", "jo")
    assert e.value.code == 409
    with pytest.raises(pp.ApiError) as e:
        p.ack("P0099", "you")
    assert e.value.code == 404


def test_duplicates_are_sent_and_marked():
    p, sent, _ = make()
    p.webhook(am(receiver="pager"))
    p.webhook(am(receiver="pager-copy"))
    assert len(sent) == 2
    assert [x["dup_of"] for x in p.list()] == [None, "P0001"]


def test_resolved_notification_closes_and_tells_who_was_paged():
    p, sent, clock = make()
    p.webhook(am(alerts=[alert("ShopDown", "fp1"), alert("ShopDown", "fp2")]))
    clock.add(130)
    p.tick()
    p.webhook(am(status="resolved", alerts=[alert("ShopDown", "fp1", status="resolved")]))
    assert p.list()[0]["resolved_at"] is None          # fp2 still firing
    p.webhook(am(status="resolved", alerts=[alert("ShopDown", "fp2", status="resolved")]))
    page = p.list()[0]
    assert page["resolved_at"] and not page["open"]
    assert [s["topic"] for s in sent if s["title"].startswith("RESOLVED")] == ["page-you", "page-jo"]
    clock.add(600)
    p.tick()
    assert not any(e["event"] == "escalate" and e["step"] == 2 for e in p.events)


def test_quiet_hours_suppress_below_min_severity():
    p, sent, _ = make({"quiet": [{"from": "18:00", "to": "07:00", "min_severity": "critical"}]})
    p.webhook(am(alerts=[alert("DiskFilling", "fpw", severity="warning")]))
    p.webhook(am(alerts=[alert("ShopDown", "fpc")]))
    assert [s["topic"] for s in sent] == ["page-you"] and sent[0]["title"].endswith("ShopDown")
    assert [e["event"] for e in p.events if e["page"] == "P0001"] == ["page", "suppressed"]


def test_mark_and_note_and_test_page():
    p, sent, _ = make()
    t = p.test(summary="drill", to="jo")
    assert t["primary"] == "jo" and t["alert"] == "PagerTest" and t["fingerprints"] == ["test-1"]
    p.note(t["id"], "jo", "handover: nothing open")
    p.mark(t["id"], "jo", "no-action")
    p.mark(t["id"], "jo", "acted")
    assert p.list()[0]["mark"] == "acted" and p.list()[0]["notes"][0]["text"] == "handover: nothing open"
    with pytest.raises(pp.ApiError):
        p.mark(t["id"], "jo", "maybe")


def test_failed_ntfy_send_is_logged_and_still_escalates():
    cfg = pp.load_config(BASE)
    clock = Clock(datetime.datetime(2026, 12, 24, 18, 1, tzinfo=UTC))
    p = pp.Pager(cfg, lambda body: (False, "connection refused"), clock=clock)
    p.webhook(am())
    clock.add(120)
    p.tick()
    sends = [e for e in p.events if e["event"] == "send"]
    assert [(s["to"], s["ok"], s["error"]) for s in sends] == [("you", False, "connection refused"),
                                                               ("jo", False, "connection refused")]


def test_restart_folds_the_log(tmp_path):
    log = tmp_path / "pager.jsonl"
    with open(log, "a") as f:
        p, _, clock = make(log=f)
        p.webhook(am())
        clock.add(125)
        p.tick()
        p.ack("P0001", "jo")
        p.webhook(am(alerts=[alert("BgpDown", "fp9")]))
    lines = [json.loads(x) for x in log.read_text().splitlines()]
    assert [e["event"] for e in lines] == ["page", "send", "escalate", "send", "ack", "page", "send"]
    assert all(e["ts"].endswith("Z") for e in lines)
    p2, sent2, clock2 = make(events=pp.read_log(str(log)))
    assert [x["id"] for x in p2.list()] == ["P0001", "P0002"] and p2.list()[0]["acked_by"] == "jo"
    p2.webhook(am(alerts=[alert("X", "fpx")]))
    assert p2.list()[-1]["id"] == "P0003"


def test_metrics():
    p, _, clock = make()
    p.webhook(am())
    clock.add(121)
    p.tick()
    p.ack("P0001", "jo")
    m = p.metrics()
    assert "pyite_pager_pages_total 1" in m and 'pyite_pager_sent_total{to="jo"} 1' in m
    assert 'pyite_pager_acks_total{by="jo"} 1' in m and "pyite_pager_escalations_total 1" in m
    assert "pyite_pager_open_pages 0" in m


def test_http_api_end_to_end():
    p, sent, _ = make()
    srv = pp.http.server.ThreadingHTTPServer(("127.0.0.1", 0), pp.make_handler(p))
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    url = f"http://127.0.0.1:{srv.server_address[1]}"

    def req(method, path, body=None, form=False):
        data = None
        headers = {}
        if body is not None:
            data = (pp.urllib.parse.urlencode(body) if form else json.dumps(body)).encode()
            headers["Content-Type"] = "application/x-www-form-urlencoded" if form else "application/json"
        r = urllib.request.Request(url + path, data=data, method=method, headers=headers)
        try:
            with urllib.request.urlopen(r) as resp:
                return resp.status, resp.read().decode()
        except pp.urllib.error.HTTPError as e:
            return e.code, e.read().decode()
    try:
        code, body = req("POST", "/alertmanager?source=am1", am())
        assert code == 200 and json.loads(body) == {"pages": ["P0001"]}
        assert req("POST", "/api/pages/P0001/ack?by=you&via=ntfy")[0] == 200     # what the ntfy button sends
        assert req("POST", "/api/pages/P0001/ack", {"by": "jo"})[0] == 409
        assert req("POST", "/api/pages/P0001/mark", {"by": "you", "outcome": "acted"}, form=True)[0] == 200
        code, body = req("GET", "/api/pages/P0001")
        page = json.loads(body)
        assert page["acked_by"] == "you" and page["mark"] == "acted" and page["source"] == "am1"
        assert [e["via"] for e in p.events if e["event"] == "ack"] == ["ntfy"]
        assert json.loads(req("GET", "/api/pages?open=1")[1]) == []
        assert json.loads(req("GET", "/api/oncall")[1])["now"] == "you"
        assert req("GET", "/healthz")[1] == "ok\n"
        assert req("POST", "/alertmanager", {"nope": 1})[0] == 400
        assert req("POST", "/alertmanager?to=bob", am())[0] == 400
        assert req("GET", "/nothing")[0] == 404
    finally:
        srv.shutdown()


def test_after_hours_stamp_and_handover():
    # 2026-12-24 is a Thursday; 18:01 UTC is 10:01 in Los Angeles
    p, _, clock = make({"timezone": "America/Los_Angeles", "office_hours": {"from": "09:00", "to": "17:00"}})
    p.webhook(am())
    clock.add(8 * 3600)                    # 18:01 local
    p.webhook(am(alerts=[alert("BgpDown", "fp9")]))
    assert [x["after_hours"] for x in p.list()] == [False, True]
    p.ack("P0002", "you")
    h = p.handover("you", "jo", "P0001 open: shop slow from isp1")
    assert h["event"] == "handover" and h["page"] is None and h["open_pages"] == ["P0001"]
    assert len(p.list()) == 2              # a handover is not a page
    p2, _, _ = make()
    p2.webhook(am())
    assert p2.list()[0]["after_hours"] is None
    with pytest.raises(pp.ConfigError, match="office_hours.days"):
        pp.load_config({**BASE, "office_hours": {"from": "09:00", "to": "17:00", "days": ["Funday"]}})
