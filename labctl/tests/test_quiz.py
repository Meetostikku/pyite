"""```quiz blocks (ICD §6.7): labctl validate checks what labctl/ui/quiz.js draws, and troubleshooting labs
have none."""
import json
import shutil
import subprocess
from pathlib import Path
from types import SimpleNamespace

import pytest
import yaml

from pyite import core
from pyite.core import quiz_errors, quiz_lint

UI = Path(__file__).resolve().parents[1] / "ui" / "quiz.js"

GOOD = """question: "r1 and r2 both show 2-Way on the LAN. Why don't they go Full?"
choices:
  - text: "Their Hello timers differ"
    why: "Then they wouldn't become neighbours at all."
  - text: "Neither is the DR or BDR"
    correct: true
    why: "On a broadcast network DROthers only go Full with the DR and BDR."
  - text: "An MTU mismatch"
    why: "That stalls them in ExStart, after 2-Way."
"""


def test_good_quiz_passes():
    assert quiz_errors(GOOD) == []


def _two(extra_a="", extra_b="correct: true"):
    return f"question: q\nchoices:\n  - {{text: a, why: w{', ' + extra_a if extra_a else ''}}}\n  - {{text: b, why: w, {extra_b}}}\n"


@pytest.mark.parametrize("src, want", [
    ("choices: [{text: a, why: w, correct: true}, {text: b, why: w}]\n", "needs a question"),
    ("question: q\n", "needs a choices: list"),
    ("question: q\nchoices: [{text: a, why: w, correct: true}]\n", "has 1 choices; give 2 to 5"),
    ("question: q\nchoices:\n" + "".join(f"  - {{text: c{i}, why: w{', correct: true' if i == 0 else ''}}}\n" for i in range(6)),
     "has 6 choices"),
    (_two(extra_b="why2: x"), "unknown key 'why2'"),
    ("question: q\nchoices: [{text: a, why: w}, {text: b, why: w}]\n", "0 choices are marked correct"),
    (_two(extra_a="correct: true"), "2 choices are marked correct"),
    ("question: q\nchoices: [{text: a, correct: true}, {text: b, why: w}]\n", "choice 1: needs why:"),
    ("question: q\nchoices: [{why: x, correct: true}, {text: b, why: w}]\n", "choice 1: needs text:"),
    (_two(extra_b='correct: "maybe"'), "correct is true or false"),
    ("question: q\nchoices: [{text: a, why: w, correct: true}, {text: A, why: w}]\n", "same text"),
    ("question: q\nmulti: true\n" + _two().split("\n", 1)[1], "multi: true is reserved"),
    ("question: q\nhint: x\n" + _two().split("\n", 1)[1], "unknown key 'hint'"),
    ("question: [unclosed\n", "not valid YAML"),
    ("- just a list\n", "a YAML mapping"),
])
def test_bad_quizzes_fail(src, want):
    errs = quiz_errors(src)
    assert any(want in e for e in errs), errs


def test_lint_gives_line_numbers():
    text = f"# T\n\n```quiz\n{GOOD}```\n\nprose\n\n```quiz\nquestion: q\nchoices: []\n```\n"
    errs = quiz_lint(text)
    assert len(errs) == 2 and all(e.startswith("README line 17: quiz:") for e in errs), errs


def test_troubleshooting_labs_have_no_quiz():
    text = f"# T\n\n```quiz\n{GOOD}```\n"
    errs = quiz_lint(text, troubleshooting=True)
    assert len(errs) == 1 and "troubleshooting labs have no quiz" in errs[0]
    assert core.is_troubleshooting(SimpleNamespace(id="ospf-troubleshooting"))
    assert not core.is_troubleshooting(SimpleNamespace(id="ospf-adjacencies-hellos"))


def test_pilot_labs_validate_clean_of_quiz_errors():
    ids = [l.id for l in core.all_labs() if (l.series and l.series["id"] == "ospf-adjacencies")
           or l.id == "ospf-reading-lsas-lsdb-and-spf"]   # by id: folder names changed in ADR-0017
    assert len(ids) == 5, ids
    for i in ids:
        lab = core.find_lab(i)
        assert "```quiz" in (lab.path / "README.md").read_text(), i
        assert not [e for e in core.validate(lab) if "quiz" in e], i


@pytest.mark.skipif(not shutil.which("node"), reason="node not installed")
def test_renderer_draws_what_the_lint_passes():
    js = f"""const Q=require({json.dumps(str(UI))});
const h=Q.card({json.dumps(yaml.safe_load(GOOD))});
if(!h.includes("Check your understanding")||(h.match(/class="qz-c"/g)||[]).length!==3) throw new Error("bad card");
if(!h.includes('data-ok="1"')) throw new Error("no right choice");
for (const bad of [{{question:"q",choices:[{{text:"a",why:"w"}},{{text:"b",why:"w"}}]}}, {{question:"q",choices:[{{text:"a",why:"w",correct:true}}]}}])
  try {{ Q.card(bad); process.exit(3); }} catch(e) {{}}
if(Q.inline("<b>x</b> `a<b` **y**")!=="&lt;b&gt;x&lt;/b&gt; <code>a&lt;b</code> <b>y</b>") throw new Error(Q.inline("<b>x</b> `a<b` **y**"));
console.log("ok")"""
    r = subprocess.run(["node", "-e", js], capture_output=True, text=True)
    assert r.returncode == 0 and r.stdout.strip() == "ok", r.stderr + r.stdout


def test_review_lint_finds_parts_without_a_quiz():
    import importlib.util
    spec = importlib.util.spec_from_file_location("review_labs", Path(__file__).resolve().parents[2] / "scripts/review-labs.py")
    rl = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(rl)
    q = f"```quiz\n{GOOD}```\n"
    parts = f"# T\n\n## Scenario\n\n## Part 1 — A\n\ntext\n\n{q}\n## Part 2 — B\n\n```bash\n## not a heading\n```\n\n## Verify\n"
    assert rl.quiz_gaps(parts) == ["Part 2 — B"]
    series = "# T\n\n## Concepts\n\n## Hellos\n\n**Task 1.** Do it.\n\n## Verify\n"
    assert rl.quiz_gaps(series) == ["Hellos"]
    assert rl.quiz_gaps(series.replace("## Verify", q + "\n## Verify")) == []


def test_review_lint_finds_exchange_parts_without_a_simulation():
    import importlib.util
    spec = importlib.util.spec_from_file_location("review_labs", Path(__file__).resolve().parents[2] / "scripts/review-labs.py")
    rl = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(rl)
    talk = "r1 sends a Hello, r2 replies with its own Hello and they exchange LSAs.\n"
    sim = "```show\ntitle: T\nsimulate:\n  - {from: r1, to: r2, label: Hello}\n```\n"
    live = "```show\ntitle: T\nlive: {link: r1:eth1, filter: proto 89}\n```\n"
    seq = "```mermaid\nsequenceDiagram\n  r1->>r2: x\n```\n"
    doc = f"# T\n\n## Part 1 — A\n\n{talk}\n{sim}\n## Part 2 — B\n\n{talk}\n{live}\n## Part 3 — C\n\nNo traffic here.\n\n## Part 4 — D\n\n{seq}\n## Verify\n"
    assert rl.sim_gaps(doc) == ["Part 2 — B", "Part 4 — D"]
    series = f"# T\n\n## Hellos\n\n{talk}\n**Task 1.** Do it.\n\n## Verify\n"
    assert rl.sim_gaps(series) == ["Hellos"]
    assert rl.sim_gaps(series.replace("## Hellos", f"## Concepts for this lab\n\n{sim}\n## Hellos")) == []
