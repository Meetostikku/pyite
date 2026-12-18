"""labctl start keeps other running labs (Gitea #251); when memory is short it stops some only with approval (#501)."""
from types import SimpleNamespace

import pytest

from pyite import cli, core, resources


@pytest.fixture
def vm(monkeypatch):
    """A VM with labs a (2000 MB), b (500 MB) and c (1000 MB) running; free memory per destroy."""
    sizes = {"new": 3000, "a": 2000, "b": 500, "c": 1000}
    st = SimpleNamespace(free=[1000], destroyed=[], running={"a", "b", "c"})
    labs = {k: SimpleNamespace(id=k, clab_name=k, series=None) for k in sizes}
    monkeypatch.setattr(cli, "_mem_free_mb", lambda: st.free[min(len(st.destroyed), len(st.free) - 1)])
    monkeypatch.setattr(resources, "estimate_mb", lambda lab, fp=None: sizes[lab.id])
    monkeypatch.setattr(resources, "_footprint", lambda: {})
    monkeypatch.setattr(core, "find_lab", lambda ref: labs[ref])
    monkeypatch.setattr(core, "topo_up", lambda lab, running=None: lab.id in st.running)

    def destroy(lab):
        st.destroyed.append(lab.id)
        st.running.discard(lab.id)
    monkeypatch.setattr(core, "destroy", destroy)
    st.labs = labs
    return st


def test_enough_memory_stops_nothing(vm):
    vm.free = [8000]
    assert cli.make_room(vm.labs["new"], {"a", "b", "c"}) == [] and vm.destroyed == []


def test_short_of_memory_approved_stops_the_largest_first_until_the_estimate_fits(vm, capsys):
    vm.free = [1000, 3000, 4000]       # estimates: 1000 + a 2000 = 3000 < 3512; + c 1000 = 4000 fits
    assert cli.make_room(vm.labs["new"], {"a", "b", "c"}, "stop") == ["a", "c"]
    out = capsys.readouterr().out
    assert "labctl would stop: a (~2000 MB), c (~1000 MB)" in out
    assert "stopping running lab a (approved" in out and "lab b" not in out


def test_short_of_memory_without_approval_refuses_and_stops_nothing(vm, monkeypatch):
    vm.free = [1000]
    monkeypatch.setattr(cli.sys.stdin, "isatty", lambda: False)
    with pytest.raises(core.LabError, match="--stop-others"):
        cli.make_room(vm.labs["new"], {"a", "b", "c"})
    assert vm.destroyed == []


@pytest.mark.parametrize("answer, stopped", [("s", ["a", "c"]), ("k", []), ("", None), ("x", None)])
def test_short_of_memory_on_a_terminal_asks(vm, monkeypatch, answer, stopped):
    vm.free = [1000, 3000, 4000]
    monkeypatch.setattr(cli.sys.stdin, "isatty", lambda: True)
    monkeypatch.setattr("builtins.input", lambda prompt: answer)
    if stopped is None:                # empty or unknown answer: cancel, nothing stopped
        with pytest.raises(core.LabError, match="cancelled"):
            cli.make_room(vm.labs["new"], {"a", "b", "c"})
        assert vm.destroyed == []
    else:
        assert cli.make_room(vm.labs["new"], {"a", "b", "c"}) == stopped == vm.destroyed


def test_keep_others_starts_at_risk_and_stops_nothing(vm, capsys):
    vm.free = [1000]
    assert cli.make_room(vm.labs["new"], {"a", "b", "c"}, "keep") == [] and vm.destroyed == []
    assert "may start slowly or fail" in capsys.readouterr().out


def test_still_short_after_the_approved_stops_warns_and_goes_on(vm, capsys):
    vm.free = [100]
    assert cli.make_room(vm.labs["new"], {"a", "b", "c"}, "stop") == ["a", "c", "b"]
    assert "warning: the VM still has only 100 MB free" in capsys.readouterr().out


def test_a_series_already_up_deploys_nothing_new(vm):
    vm.free = [10]
    assert cli.make_room(vm.labs["a"], {"b", "c"}) == [] and vm.destroyed == []


def _start(monkeypatch, argv, vm):
    monkeypatch.setattr(core, "find_lab", lambda ref: vm.labs[ref])
    monkeypatch.setattr(core, "validate", lambda lab: [])
    monkeypatch.setattr(core, "running_labs", lambda: set(vm.running))
    monkeypatch.setattr(core, "start", lambda lab: [])
    from pyite import hostcheck
    monkeypatch.setattr(hostcheck, "warnings", lambda: [])
    vm.labs["new"].title, vm.labs["new"].nodes, vm.labs["new"].links = "New", {}, []
    a = cli.build_parser().parse_args(argv)
    a.fn(a)


def test_start_keeps_others_by_default(monkeypatch, vm):
    vm.free = [9000]
    _start(monkeypatch, ["start", "new"], vm)
    assert vm.destroyed == []


def test_keep_is_still_accepted_and_changes_nothing(monkeypatch, vm):
    vm.free = [9000]
    _start(monkeypatch, ["start", "new", "--keep"], vm)
    assert vm.destroyed == []


@pytest.mark.parametrize("flag, stopped", [("--stop-others", ["a", "c"]), ("--keep-others", []), ("--keep", [])])
def test_start_flags_approve_when_memory_is_short(monkeypatch, vm, flag, stopped):
    vm.free = [1000, 3000, 4000]
    _start(monkeypatch, ["start", "new", flag], vm)
    assert vm.destroyed == stopped


def test_exclusive_stops_every_other_lab(monkeypatch, vm, capsys):
    vm.free = [9000]
    _start(monkeypatch, ["start", "new", "--exclusive"], vm)
    assert sorted(vm.destroyed) == ["a", "b", "c"]
    assert "stopping running lab a (--exclusive)" in capsys.readouterr().out
