"""Glossary (WORKBOOK_ICD §6.4): area senses, several meanings per term, inline expansions, the
not-acronym allow-list, and the shipped glossary's own format."""
from types import SimpleNamespace

import pytest
import yaml

from pyite import core


def lint(tmp_path, text, g, **data):
    (tmp_path / "README.md").write_text(text)
    lab = SimpleNamespace(path=tmp_path, data=data)
    # the glossary warnings, then the §1.2 first-use check (an error once GLOSS_FIRST_USE_IS_ERROR is on)
    return core.glossary_lint(lab, g) + (core.glossary_first_use(lab, g) if core.GLOSS_FIRST_USE_IS_ERROR else [])


CE = {"CE": {"meanings": [
    {"expansion": "Customer Edge", "short": "x", "explain": "x", "module": ["mpls", "bgp"]},
    {"expansion": "Congestion Experienced", "short": "y", "explain": "y", "module": "qos", "tags": ["ecn"]}]}}


def test_glossary_senses_pick_the_meaning_for_the_lab_area(tmp_path):
    """CO is Color-Only in networking and Central Office in voip: the lab's area picks the expansion
    that the first-use check wants."""
    g = {"CO": {"expansion": "Color-Only", "senses": {"voip": {"expansion": "Central Office"}}}}
    assert core.glossary_entry(g, "CO", "voip")["expansion"] == "Central Office"
    assert core.glossary_entry(g, "CO", "networking")["expansion"] == "Color-Only"
    text = "# T\n\nThe Central Office (CO) holds the switch.\n"
    assert lint(tmp_path, text, g, area="voip") == []
    assert lint(tmp_path, "# T\n\nThe CO office holds the switch.\n", g, area="networking") == [
        "acronyms not spelled out at first use (ICD §1.2): CO"]


def test_any_listed_meaning_counts_as_spelled_out(tmp_path):
    """CE has two meanings in networking (Q65): either expansion satisfies the first-use check."""
    assert lint(tmp_path, "# T\n\nA congestion experienced mark: CE.\n", CE) == []
    assert lint(tmp_path, "# T\n\nThe customer edge router, CE, peers with the provider.\n", CE) == []
    assert lint(tmp_path, "# T\n\nThe CE router peers with the provider.\n", CE) == [
        "acronyms not spelled out at first use (ICD §1.2): CE"]


def test_the_lab_module_or_tags_pick_a_meaning():
    g = CE["CE"]
    assert core.glossary_meaning(g, "12-mpls")["expansion"] == "Customer Edge"
    assert core.glossary_meaning(g, "08-bgp-frr".removesuffix("-frr"))["expansion"] == "Customer Edge"
    assert core.glossary_meaning(g, "11-qos")["expansion"] == "Congestion Experienced"
    assert core.glossary_meaning(g, "05-tcp", ["ecn"])["expansion"] == "Congestion Experienced"
    assert core.glossary_meaning(g, "05-tcp") is None                      # no hint matches: show them all
    assert core.glossary_meaning(g, "12-mpls", ["ecn"]) is None            # both match: show them all
    plain = {"expansion": "Router Solicitation"}
    assert core.glossary_meaning(plain, "anything") is plain and core.glossary_meanings(plain) == [plain]


def test_an_inline_expansion_that_differs_from_the_glossary_counts(tmp_path):
    """Q67: TCA is Topology Change Acknowledgment in the glossary, Traffic Conditioning Agreement in
    DiffServ; a workbook that writes "Words (TERM)" or "TERM (Words)" has spelled it out."""
    g = {"TCA": {"expansion": "Topology Change Acknowledgment"}, "MF": {"expansion": "Multi-Frequency"},
         "EXP": {"expansion": "Expedited"}}
    assert lint(tmp_path, "# T\n\nA **Traffic Conditioning Agreement (TCA)** sets the rates.\n", g) == []
    assert lint(tmp_path, "# T\n\nThe MF (More Fragments) bit says more follow.\n", g) == []
    assert lint(tmp_path, "# T\n\nThe field was first called Experimental (EXP) in 1985.\n", g) == []
    # words that don't abbreviate to the term, or that aren't a name in Title Case, don't count
    assert lint(tmp_path, "# T\n\nThe agreement between them (TCA) sets the rates.\n", g) != []
    assert lint(tmp_path, "# T\n\nThe Router Address (TCA) is wrong.\n", g) != []
    assert core.inline_expansion("TC", "the 3-bit Traffic Class (TC, 3 bits) field")


def test_field_names_on_the_allow_list_are_not_acronyms(tmp_path):
    """Q70: protocol field names (MAX-ET, IS, LS) are data in not_acronyms.yaml, not glossary terms."""
    assert {"MAX-ET", "IS", "LS"} <= core.FIELD_WORDS and {"FRR", "GET"} <= core.NOT_TERMS
    assert lint(tmp_path, "# T\n\nThe per-ES route carries the MAX-ET tag.\n", {}) == []
    assert lint(tmp_path, "# T\n\nThe per-ES route carries the QQQ-ET tag.\n", {}) == [
        "acronyms not in the glossary (add them, ICD §6.4): QQQ-ET"]


GLOSSARY = yaml.safe_load(core.GLOSSARY.read_text())
MODULES = {n for l in core.all_labs(include_off=True) for n in core._hint_names(l.data.get("module", ""))}
LAB_IDS = {l.id for l in core.all_labs(include_off=True)} | {a for l in core.all_labs(include_off=True)
                                                            for a in l.data.get("aliases") or []}


@pytest.mark.parametrize("term", sorted(t for t, g in GLOSSARY.items() if "meanings" in g))
def test_every_meaning_is_complete(term):
    """Each meaning has what the tip shows (expansion, short, explain), its own lab, and hints that
    name real modules; an entry with meanings keeps no top-level expansion to drift from them."""
    g = GLOSSARY[term]
    assert len(g["meanings"]) >= 2 and "expansion" not in g and "explain" not in g
    for m in g["meanings"]:
        assert m.get("expansion") and m.get("short") and m.get("explain"), m
        assert m.get("module") or m.get("tags"), f"{term} {m['expansion']}: give a module: or tags: hint"
        hints = [m["module"]] if isinstance(m.get("module"), str) else m.get("module") or []
        assert set(hints) <= MODULES, f"{term}: unknown module hint(s) {set(hints) - MODULES}"
        assert not m.get("lab") or m["lab"] in LAB_IDS, f"{term} {m['expansion']}: no lab {m['lab']}"
    assert core.glossary_spellings(g)[0] == g["meanings"][0]["expansion"]


FU = {"BFD": {"expansion": "Bidirectional Forwarding Detection"}, "ACK": {"expansion": "Acknowledgement"},
      "LAN": {"expansion": "Local Area Network"}}


def test_first_use_means_before_or_in_the_same_sentence(tmp_path):
    """ICD §1.2: spelled out at or before the first use; the next sentence is too late."""
    assert lint(tmp_path, "# T\n\nBidirectional Forwarding Detection (BFD) is fast. BFD again.\n", FU) == []
    assert lint(tmp_path, "# T\n\nRun BFD (Bidirectional Forwarding Detection) here.\n", FU) == []
    assert lint(tmp_path, "# T\n\nRun BFD, short for bidirectional forwarding detection, here.\n", FU) == []
    assert lint(tmp_path, "# T\n\nA virtual LAN: a separate local area network.\n", FU) == []
    assert lint(tmp_path, "# T\n\nRun BFD here. Bidirectional Forwarding Detection is fast.\n", FU) == [
        "acronyms not spelled out at first use (ICD §1.2): BFD"]


def test_a_heading_is_not_a_first_use_and_a_compound_is_not_a_use(tmp_path):
    """A heading has no hover card: the prose under it spells the term out. ACK in SYN-ACK isn't ACK."""
    assert lint(tmp_path, "# T\n\n## Why BFD\n\nBidirectional Forwarding Detection (BFD) is fast.\n", FU) == []
    text = "# T\n\nThe SYN-ACK arrives.\n\nAn Acknowledgement (ACK) follows.\n"
    assert lint(tmp_path, text, {**FU, "SYN": {"expansion": "Synchronize"}}) == []


def test_a_link_url_is_not_prose_but_its_text_is(tmp_path):
    """#2950: capitals in a link's URL (a path, a file name) aren't terms; the link text still is."""
    text = ("# T\n\nSee [the guide](https://example.org/ZZQ/QQX.html) and <https://example.org/XQZ>, "
            "or https://example.org/QZX.\n")
    assert lint(tmp_path, text, {}) == []
    assert "ZZQ" in lint(tmp_path, "# T\n\nSee [the ZZQ guide](https://example.org/a).\n", {})[0]


def test_first_use_as_an_error(tmp_path, monkeypatch):
    """Once on, GLOSS_FIRST_USE_IS_ERROR moves the §1.2 check from warnings to validate's errors."""
    (tmp_path / "README.md").write_text("# T\n\nRun BFD here. Bidirectional Forwarding Detection.\n")
    lab = SimpleNamespace(path=tmp_path, data={})
    monkeypatch.setattr(core, "GLOSS_FIRST_USE_IS_ERROR", True)
    assert core.glossary_lint(lab, FU) == []
    assert core.glossary_first_use(lab, FU) == ["acronyms not spelled out at first use (ICD §1.2): BFD"]


@pytest.mark.parametrize("path", [core.NOT_ACRONYMS, *sorted((core.REPO / "labctl" / "ui").glob("*.yaml"))],
                         ids=lambda p: p.name)
def test_shipped_glossary_files_have_no_duplicate_keys(path):
    """#896: two branches each added a top-level DISA key to glossary.yaml and git merged them without a
    conflict. PyYAML keeps the last one, so validate passed; the browser's js-yaml rejects the file and
    the UI's glossary failed to load. #924: the same with SCAP under no_preset in protocols.yaml, which
    left the capture panel with no presets. So every YAML file the browser loads (labctl/ui/*.yaml) is
    read with the loader that errors on a repeated key, at any depth."""
    core.load_block(path.read_text())


def test_duplicate_glossary_key_is_caught():
    with pytest.raises(yaml.YAMLError, match="DISA"):
        core.load_block("DISA:\n  expansion: Direct Inward System Access\n"
                        "DISA:\n  expansion: Defense Information Systems Agency\n")
