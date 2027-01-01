"""The CI observability exporter's Branch flow board: which processes count as a prehandover run (#1946), and
which failed branches were redone under a newer name."""
import importlib.util
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("ci_obs_boards", ROOT / "infra" / "ci-obs" / "exporter" / "boards.py")
boards = importlib.util.module_from_spec(spec)
spec.loader.exec_module(boards)

RUN = "47547    01:02:03 /bin/bash /home/u/pyite-agents/ci/prehandover.sh /home/u/pyite/.claude/worktrees/cur-sdwan"
WRAPPER = ("47544    01:02:04 /bin/zsh -c source /home/u/.claude/shell-snapshots/snapshot-zsh-1-abc.sh 2>/dev/null || true"
           " && eval 'bash /home/u/pyite-agents/ci/prehandover.sh /home/u/pyite/.claude/worktrees/cur-sdwan'")
TEMP_DIR = ("63373       00:15 bash /tmp/T/prehandover.bnUOJb/infra/laptop-runner/pyite-ktag.sh"
            " /tmp/T/pytest-0/test_another_state_dir")


def test_the_worktree_comes_after_the_script_not_the_script_itself():
    assert boards.prehandover_runs(RUN) == [("/home/u/pyite/.claude/worktrees/cur-sdwan", 3723)]


def test_a_zsh_wrapper_naming_the_script_is_not_a_run():
    assert boards.prehandover_runs(WRAPPER) == []


def test_both_lines_together_give_one_card():
    assert boards.prehandover_runs("\n".join([WRAPPER, RUN])) == [("/home/u/pyite/.claude/worktrees/cur-sdwan", 3723)]


def test_a_script_under_a_prehandover_temp_folder_is_not_a_run():
    assert boards.prehandover_runs(TEMP_DIR) == []


def test_days_in_etime_and_sh():
    ln = "1 2-03:04:05 sh ./prehandover.sh /w/x"
    assert boards.prehandover_runs(ln) == [("/w/x", 2 * 86400 + 3 * 3600 + 4 * 60 + 5)]


def test_a_failed_branch_redone_and_landed_is_hidden():
    br = {"x": {"state": "failed"}, "x-2": {"state": "landed"}}
    assert boards.redone("x", br)


def test_a_failed_branch_whose_redo_also_failed_still_shows():
    br = {"x": {"state": "failed"}, "x-2": {"state": "failed"}}
    assert not boards.redone("x", br) and not boards.redone("x-2", br)


def test_a_redo_in_flight_hides_the_old_failure_and_a_lookalike_name_does_not():
    br = {"fix-1": {"state": "failed"}, "fix-1-merge": {"state": "lab-testing"}, "fix-10": {"state": "landed"}}
    assert boards.redone("fix-1", br)
    assert not boards.redone("fix-10", {"fix-10": {"state": "failed"}, "fix-1": {"state": "landed"}})
