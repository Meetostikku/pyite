"""pyite-bots (images/auto/pyite-bots), the colleagues of the IT operations labs: rules validation, events
from what changed in Gitea (in a fixed order), matching, templates with a command's output, and the API calls
each action makes. Gitea is a small in-memory fake; commands on lab nodes are a fake runner."""
import importlib.machinery
import importlib.util
import json
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[2]
_loader = importlib.machinery.SourceFileLoader("pyite_bots", str(REPO / "images/auto/pyite-bots"))
_spec = importlib.util.spec_from_loader("pyite_bots", _loader)
pb = importlib.util.module_from_spec(_spec)
_loader.exec_module(pb)


class FakeGitea:
    def __init__(self):
        self.issues = {}       # (repo, n) -> issue dict
        self.comments = []     # dicts with repo
        self.labels = {"ops/tracker": {"incident": 1, "sev2": 2, "chg:approved": 3}}
        self.calls = []
        self.next_comment = 100

    def add_issue(self, repo, n, title="t", labels=(), user="you", pr=False, sha=None, state="open",
                  t="2026-12-24T18:00:00Z"):
        it = {"number": n, "title": title, "body": "", "user": {"login": user}, "state": state,
              "labels": [{"name": x} for x in labels], "html_url": f"http://git/{repo}/issues/{n}",
              "created_at": t, "updated_at": t}
        if pr:
            it.update({"head": {"ref": "fix", "sha": sha or "aaa"}, "base": {"ref": "main"}, "pull_request": {}})
        self.issues[(repo, n)] = it
        return it

    def add_comment(self, repo, n, body, user="you", t="2026-12-24T18:01:00Z"):
        self.next_comment += 1
        self.comments.append({"repo": repo, "id": self.next_comment, "body": body, "user": {"login": user},
                              "created_at": t, "issue_url": f"http://git/api/v1/repos/{repo}/issues/{n}"})
        return self.next_comment

    def pages(self, path, token):
        repo = "/".join(path.split("/")[2:4])
        if path.endswith("/labels"):
            return [{"name": k, "id": v} for k, v in self.labels.get(repo, {}).items()]
        if "/issues/comments" in path:
            return [c for c in self.comments if c["repo"] == repo]
        if "/issues?" in path:
            return [i for (r, _), i in self.issues.items() if r == repo and "head" not in i]
        if "/pulls?" in path:
            return [i for (r, _), i in self.issues.items() if r == repo and "head" in i]
        if path.startswith("/orgs/"):
            return []
        raise AssertionError(path)

    def call(self, method, path, token, body=None):
        self.calls.append((method, path, token, body))
        if method == "GET":
            parts = path.split("/")
            return self.issues[("/".join(parts[2:4]), int(parts[5]))]
        if path.endswith("/comments"):
            self.next_comment += 1
            return {"id": self.next_comment}
        return {}


RULES = {
    "gitea": "http://127.0.0.1:3000",
    "bots": {"sam": {"token_file": "x"}, "priya": {"token_file": "y"}},
    "repos": ["ops/tracker"],
    "rules": [
        {"id": "sam-status", "on": "comment", "repo": "ops/tracker", "labels": ["incident"],
         "match": r"^/ask sam (?P<what>status|rollback\?)\s*$", "as": "sam",
         "run": {"bgp": {"node": "edge1", "cmd": "vtysh -c 'show bgp summary'"}},
         "do": [{"comment": "{{ event.m.what }} on #{{ event.number }}:\n{{ run.bgp.out }}"},
                {"label_add": ["sev2"], "if": "run.bgp.rc != 0"}]},
        {"id": "priya-approve", "on": "label_added", "label": "chg:approved", "as": "priya",
         "do": [{"comment": "Approved by the service owner."}]},
        {"id": "sam-hello", "on": "issue_opened", "labels": ["incident"], "as": "sam", "once": True,
         "do": [{"comment": "I'm here, {{ event.user }}."}]},
        {"id": "sam-review", "on": "pr_updated", "as": "sam",
         "do": [{"approve": "Looks good at {{ event.pr.sha }}."}]},
        {"id": "lee-later", "on": "timer", "after": 60, "as": "sam",
         "target": {"repo": "ops/tracker", "number": 1}, "do": [{"close": True}]},
    ],
}


def make(rules=None, runner=None, existing=None):
    data = json.loads(json.dumps(rules or RULES))
    if existing:
        data["existing"] = existing
    cfg = pb.load_rules(data, read_tokens=False)
    cfg["bots"]["sam"]["token"], cfg["bots"]["priya"]["token"] = "TOK-sam", "TOK-priya"
    cfg["reader_token"] = "TOK-admin"
    g = FakeGitea()
    clock = [1000.0]
    ran = []

    def fake_run(node, cmd):
        ran.append((node, cmd))
        return "Neighbor 100.64.1.0 Established", 0
    b = pb.Bots(cfg, g, runner=runner or fake_run, state={}, clock=lambda: clock[0], sleep=lambda s: None)
    return b, g, ran, clock


def posts(g, token=None):
    return [(m, p, (body or {}).get("body") if isinstance(body, dict) else body)
            for m, p, t, body in g.calls if m != "GET" and (token is None or t == token)]


def test_existing_is_skipped_on_first_cycle_then_new_events_fire():
    b, g, ran, _ = make()
    g.add_issue("ops/tracker", 1, labels=["incident"])
    g.add_comment("ops/tracker", 1, "/ask sam status")
    assert b.cycle() == []
    g.add_comment("ops/tracker", 1, "/ask sam status", t="2026-12-24T18:05:00Z")
    assert b.cycle() == ["sam-status"]
    assert ran == [("edge1", "vtysh -c 'show bgp summary'")]
    assert posts(g) == [("POST", "/repos/ops/tracker/issues/1/comments",
                         "status on #1:\nNeighbor 100.64.1.0 Established")]
    assert all(t == "TOK-sam" for m, p, t, _ in g.calls if m == "POST")
    assert b.cycle() == []      # nothing new


def test_replay_fires_existing_and_label_on_open():
    b, g, _, _ = make(existing="replay")
    g.add_issue("ops/tracker", 1, labels=["incident", "chg:approved"], user="you")
    assert b.cycle() == ["sam-hello", "priya-approve"]
    g.add_issue("ops/tracker", 2, labels=["incident"])
    assert b.cycle() == []      # sam-hello is once: true


def test_bot_comments_and_unlabeled_issues_dont_trigger():
    b, g, _, _ = make()
    g.add_issue("ops/tracker", 1, labels=[])
    b.cycle()
    g.add_comment("ops/tracker", 1, "/ask sam status")           # no incident label
    g.add_issue("ops/tracker", 2, labels=["incident"], user="sam")
    g.add_comment("ops/tracker", 2, "/ask sam status", user="priya")   # a bot
    g.add_comment("ops/tracker", 2, "please /ask sam status")    # doesn't match ^...$
    assert b.cycle() == []


def test_label_added_and_removed_and_action_condition():
    b, g, _, _ = make(runner=lambda n, c: ("connection refused", 255))
    g.add_issue("ops/tracker", 1, labels=["incident"])
    b.cycle()
    g.issues[("ops/tracker", 1)]["labels"].append({"name": "chg:approved"})
    g.add_comment("ops/tracker", 1, "/ask sam rollback?")
    assert b.cycle() == ["priya-approve", "sam-status"]
    acts = posts(g)
    assert acts[0] == ("POST", "/repos/ops/tracker/issues/1/comments", "Approved by the service owner.")
    assert acts[2][:2] == ("POST", "/repos/ops/tracker/issues/1/labels")
    assert g.calls[-1][3] == {"labels": [2]}     # sev2 added, as rc != 0


def test_fixed_order_by_time_then_number():
    b, g, _, _ = make()
    g.add_issue("ops/tracker", 1, labels=["incident"])
    g.add_issue("ops/tracker", 2, labels=["incident"])
    b.cycle()
    g.add_comment("ops/tracker", 2, "/ask sam status", t="2026-12-24T18:02:00Z")
    g.add_comment("ops/tracker", 1, "/ask sam status", t="2026-12-24T18:03:00Z")
    b.cycle()
    assert [p for _, p, _ in posts(g)] == ["/repos/ops/tracker/issues/2/comments", "/repos/ops/tracker/issues/1/comments"]


def test_pr_updated_approves_at_head():
    b, g, _, _ = make()
    g.add_issue("ops/tracker", 5, pr=True, sha="aaa")
    b.cycle()
    g.issues[("ops/tracker", 5)]["head"]["sha"] = "bbb"
    assert b.cycle() == ["sam-review"]
    m, p, _, body = g.calls[-1]
    assert (m, p) == ("POST", "/repos/ops/tracker/pulls/5/reviews")
    assert body == {"event": "APPROVED", "body": "Looks good at bbb.", "commit_id": "bbb"}


def test_timer_fires_once_after_start():
    b, g, _, clock = make()
    g.add_issue("ops/tracker", 1)
    b.cycle()
    clock[0] += 59
    assert b.cycle() == []
    clock[0] += 1
    assert b.cycle() == ["lee-later"]
    assert g.calls[-1][:2] == ("PATCH", "/repos/ops/tracker/issues/1") and g.calls[-1][3] == {"state": "closed"}
    clock[0] += 600
    assert b.cycle() == []


def test_failed_action_is_logged_and_next_runs(tmp_path):
    rules = json.loads(json.dumps(RULES))
    rules["rules"][0]["do"] = [{"label_add": ["no-such-label"]}, {"comment": "still here"}]
    b, g, _, _ = make(rules=rules)
    log = tmp_path / "bots.jsonl"
    b.logf = open(log, "a")
    g.add_issue("ops/tracker", 1, labels=["incident"])
    b.cycle()
    g.add_comment("ops/tracker", 1, "/ask sam status")
    b.cycle()
    b.logf.close()
    recs = [json.loads(x) for x in log.read_text().splitlines()]
    assert [(r["action"], r.get("ok")) for r in recs] == [("run", None), ("label_add", False), ("comment", True)]
    assert "no-such-label" in recs[1]["error"]


@pytest.mark.parametrize("change, msg", [
    (lambda r: r["rules"][0].pop("match"), "needs match"),
    (lambda r: r["rules"][0].update({"as": "bob"}), "not in bots"),
    (lambda r: r["rules"][0].update({"on": "push"}), "on must be"),
    (lambda r: r["rules"][1].update({"id": "sam-status"}), "used twice"),
    (lambda r: r["rules"][0]["do"].append({"comment": "{{ oops"}), "template"),
    (lambda r: r["rules"][0]["do"].append({"comment": "x", "close": True}), "exactly one action"),
    (lambda r: r["rules"][0].update({"repo": "other/repo"}), "not in repos"),
    (lambda r: r["rules"][0].update({"match": "("}), "match"),
    (lambda r: r.update({"existing": "maybe"}), "existing"),
])
def test_rules_errors(change, msg):
    r = json.loads(json.dumps(RULES))
    change(r)
    with pytest.raises(pb.RulesError, match=msg):
        pb.load_rules(r, read_tokens=False)


def test_strict_undefined_in_templates():
    rules = json.loads(json.dumps(RULES))
    rules["rules"][0]["do"] = [{"comment": "{{ run.nope.out }}"}]
    b, g, _, _ = make(rules=rules)
    g.add_issue("ops/tracker", 1, labels=["incident"])
    b.cycle()
    g.add_comment("ops/tracker", 1, "/ask sam status")
    b.cycle()
    assert not [c for c in g.calls if c[1].endswith("/comments")]


def test_cut_keeps_last_lines():
    out = "\n".join(str(i) for i in range(50))
    assert pb.cut(out, 3) == "[... 47 lines cut]\n47\n48\n49"
    assert pb.cut("", 3) == ""


def test_rules_file_from_yaml(tmp_path):
    """`on:` is a YAML 1.1 boolean to PyYAML; the loader takes it as the trigger."""
    (tmp_path / "tok").write_text("t\n")
    f = tmp_path / "rules.yaml"
    f.write_text(f"""bots: {{sam: {{token_file: {tmp_path / 'tok'}}}}}
repos: [ops/tracker]
rules:
  - id: r1
    on: comment
    match: '^/ask sam status'
    as: sam
    do: [{{comment: "{{{{ event.number }}}}"}}]
""")
    cfg = pb.read_rules(str(f))
    assert cfg["rules"][0]["on"] == "comment" and cfg["bots"]["sam"]["token"] == "t"


def test_run_cmd_is_a_template_and_regex_helpers():
    """#1593: run.cmd renders with the event; ops-change's `is search` test and `re_search` filter."""
    rules = json.loads(json.dumps(RULES))
    rules["rules"] = [{"id": "follow", "on": "comment", "match": r"^/follow (?P<path>\S+)$", "as": "sam",
                       "if": "event.body is search('(?m)^### Rollback trigger\\\\s+.*\\\\d')",
                       "run": {"f": {"node": "ctl", "cmd": "rb-follow --ref {{ event.pr.sha }} {{ event.m.path }}"}},
                       "do": [{"comment": "{{ event.body | re_search('trigger\\\\s+(.*)', 1) }}|{{ run.f.cmd }}"}]}]
    b, g, ran, _ = make(rules=rules)
    pr = g.add_issue("ops/tracker", 5, pr=True, sha="abc123")
    b.cycle()
    pr["body"] = "### Rollback trigger\nloss over 1 % for 30 s"
    g.add_comment("ops/tracker", 5, "/follow runbooks/drain.md")
    assert b.cycle() == ["follow"]
    assert ran == [("ctl", "rb-follow --ref abc123 runbooks/drain.md")]
    assert posts(g)[-1][2] == "loss over 1 % for 30 s|rb-follow --ref abc123 runbooks/drain.md"
    pr["body"] = "### Rollback trigger\nwhen it looks bad"
    g.add_comment("ops/tracker", 5, "/follow runbooks/drain.md")
    assert b.cycle() == []
    bad = json.loads(json.dumps(rules))
    bad["rules"][0]["run"]["f"]["cmd"] = "x {{ oops"
    with pytest.raises(pb.RulesError, match="run.f.cmd"):
        pb.load_rules(bad, read_tokens=False)
