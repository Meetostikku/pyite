"""pyite/sse carries a copy of pyite/ident's scripted browser, pyite-sso-walk (sse-pop-ztna-proxy signs in from
home, a pyite/sse node), with one addition: https pages, checked against --cacert. The copy may only add lines
to the original (and wrap its one HTTPConnection line), so a fix to one is made to both."""
import difflib
from pathlib import Path

IMAGES = Path(__file__).resolve().parents[2] / "images"


def test_sse_walk_only_adds_to_ident_walk():
    a = (IMAGES / "ident" / "pyite-sso-walk").read_text().splitlines()
    b = (IMAGES / "sse" / "pyite-sso-walk").read_text().splitlines()
    for op, i1, i2, j1, j2 in difflib.SequenceMatcher(None, a, b, autojunk=False).get_opcodes():
        if op in ("equal", "insert"):
            continue
        # the one line the copy wraps: plain http stays as it was, under an `else:`
        assert op == "replace" and a[i1:i2] == ["        conn = http.client.HTTPConnection(node, port, timeout=self.a.timeout)"], \
            f"images/sse/pyite-sso-walk differs from images/ident's at line {i1 + 1}: {a[i1:i2]} -> {b[j1:j2]}"
        assert any("http.client.HTTPConnection(node, port, timeout=self.a.timeout)" in x for x in b[j1:j2])
