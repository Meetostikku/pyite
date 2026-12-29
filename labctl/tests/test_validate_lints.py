"""labctl validate lints on workbook commands: the traffic budget's ECMP exception (ICD §8.6, #247)."""
import types

from pyite import core

P8 = "iperf3 -c 192.168.2.10 -b 5M -P 8 -t 5"


def test_eight_streams_only_where_marked_ecmp():   # #247
    assert core.traffic_errors("iperf3 -c 192.168.2.10 -b 5M -P 4 -t 5") == []
    assert any("exceeds 4 streams" in e and "ecmp: true" in e for e in core.traffic_errors(P8))
    assert core.traffic_errors(P8, ecmp={P8}) == []
    assert core.traffic_errors("iperf3  -c 192.168.2.10 -b 5M -P 8 -t 5", ecmp={core._norm(P8)}) == []
    assert any("exceeds 8 streams" in e for e in core.traffic_errors("iperf3 -c x -b 5M -P 9 -t 5", ecmp={"iperf3 -c x -b 5M -P 9 -t 5"}))
    big = "iperf3 -c x -b 10M -P 8 -t 5"
    assert any("40M in all" in e for e in core.traffic_errors(big, ecmp={big}))


def _lab(tmp_path, tests, readme):
    (tmp_path / "README.md").write_text(readme)
    return types.SimpleNamespace(data={"tests": tests}, path=tmp_path)


def test_readme_blocks_may_run_a_marked_tests_command(tmp_path):   # #247
    lab = _lab(tmp_path, [{"name": "ECMP", "node": "h1", "cmd": P8, "ecmp": True}], "")
    assert core.ecmp_cmds(lab) == {P8}
    assert core.ecmp_cmds(_lab(tmp_path, [{"name": "ECMP", "node": "h1", "cmd": P8}], "")) == set()
    assert core.ecmp_cmds(_lab(tmp_path, [{"name": "ECMP", "node": "h1", "cmd": P8, "ecmp": "yes"}], "")) == set()


RESTARTS = ["kill -TERM $(pidof ospfd)", "kill -9 $(pidof bgpd)", "sudo pkill -x isisd", "killall ldpd",
            "kill $(cat /var/run/frr/ospfd.pid)", "systemctl restart frr", "service frr restart",
            "/usr/lib/frr/frrinit.sh restart", "kill -s KILL $(pidof bfdd)", "sh -c 'kill -9 $(pidof pimd)'"]
NOT_RESTARTS = ["kill -HUP $(cat /run/sshd.pid)", "pkill -HUP -x prometheus", "kill -USR2 $(cat /var/run/suricata.pid)",
                "kill -STOP $(pidof ospfd)", "kill -s HUP $(pidof ospfd)", "kill -CONT $(pidof bgpd)",
                "clear ip ospf process", "kill 1234", "ps ax | grep ospfd", "systemctl restart snmpd",
                "graceful-restart prepare ip ospf"]


def test_what_counts_as_restarting_an_frr_daemon():   # #249
    for c in RESTARTS:
        assert core.RESTART_RE.search(c), c
    for c in NOT_RESTARTS:
        assert not core.RESTART_RE.search(c), c


def _readme(tmp_path, text):
    (tmp_path / "README.md").write_text(text)
    return types.SimpleNamespace(path=tmp_path, data={})


def test_a_restart_step_needs_a_write_memory_reminder_near_it(tmp_path):   # #249
    bare = "**3. Restart ospfd.**\n\n```bash on:r2\nkill -TERM $(pidof ospfd)\n```\n"
    w = core.restart_lint(_readme(tmp_path, "# Lab\n\n" + bare))
    assert len(w) == 1 and "line 6" in w[0] and "write memory" in w[0]
    saved = "Save first:\n\n```on:r2\nwrite memory\n```\n\n" + bare
    assert core.restart_lint(_readme(tmp_path, saved)) == []
    told = "Run `write memory` on r2 first, or the lines you typed are lost.\n\n" + bare
    assert core.restart_lint(_readme(tmp_path, told)) == []
    far = "Save: `write memory`.\n" + "filler\n" * core.RESTART_WINDOW + bare
    assert len(core.restart_lint(_readme(tmp_path, far))) == 1
    # inline code in prose counts too (a learner may copy it); output blocks and other signals don't
    assert len(core.restart_lint(_readme(tmp_path, "We killed it (`kill -9 $(pidof bgpd)`).\n"))) == 1
    out = "```text\nkill -9 $(pidof bgpd)\n```\n\n```bash on:h1\nkill -HUP $(cat /run/sshd.pid)\n```\n"
    assert core.restart_lint(_readme(tmp_path, out)) == []


def test_module_titles_start_with_a_capital():
    # #342: the dashboard showed "01 how networks move data": module titles are shown as written
    import yaml
    from pathlib import Path
    labs = Path(__file__).resolve().parents[2] / "labs"
    low = [str(f.relative_to(labs)) for f in sorted(labs.glob("*/module.yaml"))
           if str((yaml.safe_load(f.read_text()) or {}).get("title") or "X")[:1].islower()]
    assert low == []


def test_links_to_moved_documentation_sites_warn(tmp_path):   # Q64, #648
    text = ("# Lab\n\nSee [the guide](https://infocenter.nokia.com/public/7750SR/index.jsp).\n"
            "Old: https://www.juniper.net/documentation/en_US/junos/topics/reference/x.html\n"
            "Also moved: https://www.juniper.net/documentation/us/en/software/junos/cli-reference/x.html\n"
            "Nokia now: https://documentation.nokia.com/sr/23-10/index.html\n"
            "Juniper now: https://networkingdocs.hpe.com/documentation/us/en/software/junos/x.html\n")
    w = core.link_lint(_readme(tmp_path, text))
    assert len(w) == 3 and "line 5" in w[2]
    assert "line 3" in w[0] and "documentation.nokia.com" in w[0]
    assert "line 4" in w[1] and "networkingdocs.hpe.com" in w[1]
    assert core.link_lint(_readme(tmp_path, text), rules=[{"match": r"://example\.org/", "use": "x"}]) == []


def test_the_moved_hosts_list_is_data_that_loads():   # Q64, #648
    rules = core.deprecated_links()
    assert rules and all(p.pattern and use for p, use in rules)
    assert any(p.search("https://infocenter.nokia.com/public/") for p, _ in rules)


def test_a_part_with_no_show_card_warns(tmp_path):   # #690
    readme = ("## Concepts\n\n```show\ntitle: x\n```\n\n"
              "## Part 1 — Has one\n\ntext\n\n```show\ntitle: A\nsimulate: []\n```\n\n"
              "## Part 2 — Has none\n\n```text\n```show\n```\n\n**Task 1.** do it\n\n## Verify\n")
    assert core.show_gaps(readme) == ["Part 2 — Has none"]     # a ```show line inside another fence doesn't count
    series = "## Turn it on\n\n**Task 1.** x\n\n```show\ntitle: A\n```\n\n## Break it\n\n**Task 2.** y\n\n## Verify\n"
    assert core.show_gaps(series) == ["Break it"]              # no '## Part N': H2 sections with a Task are Parts
    (tmp_path / "README.md").write_text(readme)
    lab = types.SimpleNamespace(path=tmp_path, reading=False)
    assert core.part_show_lint(lab) == ["Part 'Part 2 — Has none' has no ```show card (ICD §4.2, §6: at least one per Part)"]
    assert core.part_show_lint(types.SimpleNamespace(path=tmp_path, reading=True)) == []


def test_unknown_lab_yaml_keys_warn(tmp_path):
    # a key labctl doesn't read is ignored without a word: validate says so (audit Dec 26, finding 11)
    (tmp_path / "lab.yaml").write_text("title: T\nuid: 01J\nsummery: one line\nprereqs: [x]\nrequires: [x]\n")
    lab = core.load_lab_data(tmp_path, core._read_mapping(tmp_path / "lab.yaml") | {"id": "t"})
    lab.data["_yaml_keys"] = list(core._read_mapping(tmp_path / "lab.yaml"))
    w = core.keys_lint(lab)
    assert len(w) == 2
    assert "'prereqs'" in w[0] and "'summery'" in w[1] and "did you mean 'summary'" in w[1]
    lab.data["_yaml_keys"] = ["title", "uid", "requires", "checks"]
    assert core.keys_lint(lab) == []


def test_load_records_the_keys_as_written():
    lab = next(l for l in core.all_labs(include_off=True) if l.series)   # a series step and a plain lab
    plain = next(l for l in core.all_labs(include_off=True) if not l.series)
    for l in (lab, plain):
        assert "title" in l.data["_yaml_keys"] and "module" not in l.data["_yaml_keys"]


def test_an_unknown_lab_yaml_key_fails_validate(monkeypatch, capsys):
    # an error in `labctl validate` since every lab was clean (Dec 28, #2753); lab start doesn't check it
    import argparse
    from pyite import cli
    lab = core.all_labs(include_off=True)[0]
    monkeypatch.setattr(core, "keys_lint", lambda l: ["lab.yaml: unknown key 'summery'"])
    assert cli.cmd_validate(argparse.Namespace(labs=[lab.id], strict=False)) == 1
    assert "unknown key 'summery'" in capsys.readouterr().out
