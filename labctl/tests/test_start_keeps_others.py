"""labctl start keeps other running labs; it stops some only when memory is short (Gitea #251)."""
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


def test_short_of_memory_stops_the_largest_first_until_it_fits(vm, capsys):
    vm.free = [1000, 3000, 4000]       # after a: 3000 < 3000 + 512; after c: 4000 fits
    assert cli.make_room(vm.labs["new"], {"a", "b", "c"}) == ["a", "c"]
    out = capsys.readouterr().out
    assert "stopping running lab a: new needs about 3000 MB (+512 MB spare) and the VM has 1000 MB free" in out
    assert "stopping running lab c:" in out and "lab b" not in out


def test_still_short_after_stopping_all_warns_and_goes_on(vm, capsys):
    vm.free = [100]
    assert cli.make_room(vm.labs["new"], {"a", "b", "c"}) == ["a", "c", "b"]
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


def test_exclusive_stops_every_other_lab(monkeypatch, vm, capsys):
    vm.free = [9000]
    _start(monkeypatch, ["start", "new", "--exclusive"], vm)
    assert sorted(vm.destroyed) == ["a", "b", "c"]
    assert "stopping running lab a (--exclusive)" in capsys.readouterr().out
