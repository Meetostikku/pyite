"""Report a problem (Gitea #2845): the issue builders in labctl/ui/report.js, run under node (skipped where
node isn't installed). The report carries the lab id, the Part, the browser and the PYITE version, and nothing
else; the link is GitHub's issues/new with title, body and a label the repo has; a link too long for GitHub
is flagged so the dialog offers Copy report instead."""
import json
import shutil
import subprocess
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

import pytest

UI = Path(__file__).resolve().parents[1] / "ui"

BASE = {"kind": "text", "text": "Part 2 says ARP is layer 4.\nIt's layer 2.5 at most.", "lab": "basics-ethernet-arp",
        "part": "Part 2: Who has 10.0.0.2?", "browser": "Firefox 133", "version": "0.3.1 (commit 1a2b3c4d)"}


def js(expr: str):
    node = shutil.which("node")
    if not node:
        pytest.skip("node is not installed")
    prog = f"const R = require({json.dumps(str(UI / 'report.js'))}); console.log(JSON.stringify({expr}))"
    return json.loads(subprocess.run([node, "-e", prog], capture_output=True, text=True, timeout=20, check=True).stdout)


def url_of(f, max_=None):
    arg = json.dumps(f) + (f", {max_}" if max_ else "")
    return js(f"R.issueUrl({arg})")


def query(url):
    u = urlsplit(url)
    return f"{u.scheme}://{u.netloc}{u.path}", {k: v[0] for k, v in parse_qs(u.query).items()}


def test_link_is_github_new_issue_with_title_body_and_label():
    r = url_of(BASE)
    assert not r["tooLong"]
    where, q = query(r["url"])
    assert where == "https://github.com/Meetostikku/pyite/issues/new"
    assert q["title"] == "[basics-ethernet-arp] Wrong in the text: Part 2 says ARP is layer 4."
    assert q["labels"] == "documentation"
    assert "Part 2 says ARP is layer 4.\nIt's layer 2.5 at most." in q["body"]   # the learner's words, as typed
    assert set(q) == {"title", "body", "labels"}


@pytest.mark.parametrize("kind,label", [("text", "documentation"), ("lab", "bug"), ("other", None), ("nonsense", None)])
def test_label_matches_the_choice(kind, label):
    _, q = query(url_of({**BASE, "kind": kind})["url"])
    assert q.get("labels") == label


def test_body_has_exactly_the_four_fields():
    body = js(f"R.body({json.dumps(BASE)})")
    assert "- **Lab:** `basics-ethernet-arp`" in body
    assert "- **Part:** Part 2: Who has 10.0.0.2?" in body
    assert "- **Browser:** Firefox 133" in body
    assert "- **PYITE:** 0.3.1 (commit 1a2b3c4d)" in body
    assert [ln.split(":**")[0] for ln in body.splitlines() if ln.startswith("- **")] == ["- **Lab", "- **Part", "- **Browser", "- **PYITE"]


def test_a_section_that_isnt_a_part_goes_as_a_section():
    """#3000: the Introduction (or Before you start, the Reference) is reported as a Section, not a Part."""
    body = js(f"R.body({json.dumps({**BASE, 'part': 'Introduction', 'section': True})})")
    assert "- **Section:** Introduction" in body and "**Part:**" not in body
    assert [ln.split(":**")[0] for ln in body.splitlines() if ln.startswith("- **")] == ["- **Lab", "- **Section", "- **Browser", "- **PYITE"]


def test_fields_nothing_else_goes_with_it():
    # extra keys a caller might pass (a learner name, the full user agent) never reach the report
    leaky = {**BASE, "learner": "Fluffhead", "userAgent": "Mozilla/5.0 (Macintosh) secret", "email": "a@b.c"}
    r = url_of(leaky)
    for s in ("Fluffhead", "Macintosh", "a@b.c"):
        assert s not in r["url"] and s not in js(f"R.plain({json.dumps(leaky)})")


def test_missing_fields_say_so():
    body = js("R.body({kind: 'other', text: '  '})")
    assert "(not filled in)" in body
    assert "- **Lab:** none open" in body and "- **Part:** not known" in body
    assert "- **Browser:** unknown" in body and "- **PYITE:** unknown" in body
    assert js("R.title({kind: 'other', text: ''})") == "[pyite] Problem"


def test_encoding_round_trips_markup_and_unicode():
    text = 'a & b = c? #5 <script>alert("x")</script> 100% + ünïcode ✓\n\n`vtysh -c "show ip route"`'
    r = url_of({**BASE, "kind": "lab", "text": text})
    assert "+" not in r["url"].split("?", 1)[1]   # spaces are %20, and a literal + is %2B
    assert " " not in r["url"] and "<" not in r["url"] and "\n" not in r["url"]
    _, q = query(r["url"])
    assert text in q["body"]


def test_title_is_first_line_and_capped():
    t = js(f"R.title({json.dumps({**BASE, 'text': 'x' * 200 + chr(10) + 'second line'})})")
    assert t.startswith("[basics-ethernet-arp] Wrong in the text: ") and t.endswith("…")
    assert "second line" not in t and len(t.split(": ", 1)[1]) == 60


def test_length_cap():
    assert js("R.MAX_URL") == 8000
    assert url_of({**BASE, "text": "y" * 8000})["tooLong"] is True
    assert url_of({**BASE, "text": "y" * 500})["tooLong"] is False
    r = url_of(BASE, 100)   # the cap is on the whole link
    assert r["tooLong"] is True and len(r["url"]) > 100
    n = len(url_of(BASE)["url"])
    assert url_of(BASE, n)["tooLong"] is False and url_of(BASE, n - 1)["tooLong"] is True


def test_copy_text_has_title_and_body():
    plain = js(f"R.plain({json.dumps(BASE)})")
    title, body = js(f"R.title({json.dumps(BASE)})"), js(f"R.body({json.dumps(BASE)})")
    assert plain == f"{title}\n\n{body}"


@pytest.mark.parametrize("ua,name", [
    ("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36", "Chrome 131"),
    ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36 Edg/131.0.2903.86", "Edge 131"),
    ("Mozilla/5.0 (X11; Linux x86_64; rv:133.0) Gecko/20100101 Firefox/133.0", "Firefox 133"),
    ("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Safari/605.1.15", "Safari 18.2"),
    ("", "unknown"),
])
def test_browser_name_is_family_and_version_only(ua, name):
    assert js(f"R.browserName({json.dumps(ua)})") == name


def test_page_never_sends_the_report_itself():
    src = (UI / "report.js").read_text()
    for call in ("fetch(", "sendBeacon", "XMLHttpRequest", "new Image", "WebSocket"):
        assert call not in src, call
