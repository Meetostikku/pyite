"""labctl validate reads workbook blocks at least as strictly as the Workbook's js-yaml (#689): what the UI
can't parse must fail validate, not just break the card."""
from pyite.core import figure_lint, hash_cut_lint, load_block, show_lint


def _show(body):
    return show_lint(f"# T\n\n```show\n{body}```\n", set(), {}, set(), reading=True)


def test_unquoted_colon_space_in_a_simulate_caption_fails():
    # the voip-troubleshooting caption that broke the card ("bad indentation of a mapping entry" in the UI)
    errs = _show("title: Six one-way legs\nsimulate:\n  - caption: about 10 seconds (8 s, then 2 s for the "
                 "report): 500 packets at 50 a second.\n    send: []\n")
    assert any("README.md line 6, in the block at line 3" in e and "Hint: quote the caption" in e for e in errs), errs


def test_a_key_given_twice_fails_as_in_the_ui():
    errs = _show("title: one\nsimulate:\n  - caption: first\n    caption: second\n")
    assert any("duplicated mapping key 'caption'" in e and "README.md line 7" in e for e in errs), errs
    errs = figure_lint("# T\n\n```figure\ntype: address\ntitle: a\ntitle: b\naddress: \"10.0.0.0/8\"\n```\n")
    assert any("duplicated mapping key 'title'" in e for e in errs), errs


def test_what_js_yaml_accepts_still_loads():
    assert load_block("a: &x {p: 1}\nb: {<<: *x, p: 2}\n") == {"a": {"p": 1}, "b": {"p": 2}}
    assert load_block("send: [{path: [a, b], label: x:y}]\n") == {"send": [{"path": ["a", "b"], "label": "x:y"}]}
    assert load_block("- {a: 1}\n- {a: 1}\n") == [{"a": 1}, {"a": 1}]


def test_an_unquoted_hash_in_a_caption_fails():
    # #850: YAML read " #!/bin/bash" as a comment, so the card showed half a caption
    errs = hash_cut_lint("# T\n\n```show\ntitle: t\nstage: {nodes: [{id: a}]}\nsimulate:\n"
                         "  - caption: The kernel reads #!/bin/bash and starts bash.\n```\n")
    assert len(errs) == 1 and "README.md line 7" in errs[0] and "Quote the caption" in errs[0], errs
    hits = hash_cut_lint("```show\nsimulate:\n  - {caption: x #1, send: []}\n"
                         "  - {value: 5, about: \"code #3\"}\n  - caption: \"quoted #2\"\n  - caption: no hash\n```\n")
    assert len(hits) == 1 and "line 3" in hits[0], hits
