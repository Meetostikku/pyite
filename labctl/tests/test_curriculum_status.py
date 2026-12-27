"""scripts/curriculum-status.py --check: a built module whose section left docs/CURRICULUM.md fails it (Gitea #1647)."""
import importlib.util
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("curriculum_status", ROOT / "scripts" / "curriculum-status.py")
cs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cs)


def without(text: str, module: str) -> str:
    """The doc with one module's whole section cut out, as the regenerate commit f40acaaf3 did."""
    return re.sub(rf"^### {module} — .*?(?=^##)", "", text, count=1, flags=re.M | re.S)


def test_every_built_module_has_a_section():
    assert cs.missing_modules(cs.DOC.read_text(), cs.lab_state()) == []


def test_a_built_module_without_its_section_is_reported():
    text, state = cs.DOC.read_text(), cs.lab_state()
    for module in ("obs-flows", "k8s-routing", "ospf"):
        cut = without(text, module)
        assert f"### {module} — " not in cut
        assert cs.missing_modules(cut, state) == [module]


def test_a_module_with_no_built_lab_needs_no_section():
    text = cs.DOC.read_text()
    assert cs.missing_modules(text, {}) == [], "nothing built: no section is required"
