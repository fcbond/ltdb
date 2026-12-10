"""Tests for scripts/opam-env.sh: switch choice and the dune/grew check.

A fake ``opam`` stands in for the real one, with switches that are
directories under a temporary root, so nothing here needs OCaml.
"""

from __future__ import annotations

import subprocess
from pathlib import Path

import pytest

OPAM_ENV = Path(__file__).resolve().parents[1] / "scripts" / "opam-env.sh"

FAKE_OPAM = """#!/bin/sh
# switches are the directories under $FAKE_OPAM_ROOT
if [ "$1" = switch ]; then
  ls "$FAKE_OPAM_ROOT"
  exit 0
fi
if [ "$1" = env ]; then
  switch=$FAKE_OPAM_CURRENT
  for arg in "$@"; do
    case "$arg" in --switch=*) switch=${arg#--switch=} ;; esac
  done
  echo "export OPAM_SWITCH_PREFIX='$FAKE_OPAM_ROOT/$switch';"
  echo "export PATH='$FAKE_OPAM_ROOT/$switch/bin':\\"\\$PATH\\";"
fi
"""


def make_tool(directory: Path, name: str) -> Path:
    """Create an executable stub called *name* in *directory*."""
    directory.mkdir(parents=True, exist_ok=True)
    tool = directory / name
    tool.write_text("#!/bin/sh\n")
    tool.chmod(0o755)
    return tool


@pytest.fixture
def fake(tmp_path: Path) -> dict:
    """A fake opam root with a ``default`` switch, and a PATH to reach it."""
    root = tmp_path / "opam"
    opam_bin = tmp_path / "bin"
    make_tool(opam_bin, "opam").write_text(FAKE_OPAM)
    (root / "default" / "bin").mkdir(parents=True)
    env = {
        "HOME": str(tmp_path / "home"),
        "PATH": f"{opam_bin}:/usr/bin:/bin",
        "FAKE_OPAM_ROOT": str(root),
        "FAKE_OPAM_CURRENT": "default",
    }
    return {"root": root, "env": env, "tmp": tmp_path}


def run_check(env: dict) -> subprocess.CompletedProcess:
    """Source opam-env.sh in a strict shell and run the tool check."""
    script = (
        f"set -euo pipefail; source '{OPAM_ENV}'; "
        "ltdb_check_opam_tools; command -v dune grew"
    )
    return subprocess.run(
        ["bash", "-c", script], env=env, capture_output=True, text=True, check=False
    )


def test_tools_in_dedicated_switch_pass(fake: dict) -> None:
    """dune and grew both in the grammary switch: accepted and on PATH."""
    switch_bin = fake["root"] / "grammary" / "bin"
    make_tool(switch_bin, "dune")
    make_tool(switch_bin, "grew")
    result = run_check(fake["env"])
    assert result.returncode == 0, result.stderr
    assert result.stdout.split() == [str(switch_bin / "dune"), str(switch_bin / "grew")]


def test_grew_from_another_switch_is_rejected(fake: dict) -> None:
    """A grammary switch without grew must not fall back to another switch."""
    make_tool(fake["root"] / "grammary" / "bin", "dune")
    other = fake["root"] / "default" / "bin"
    make_tool(other, "grew")
    env = dict(fake["env"], PATH=f"{fake['env']['PATH']}:{other}")
    result = run_check(env)
    assert result.returncode == 1
    assert "grew is not installed in the opam switch 'grammary'" in result.stderr
    assert str(other / "grew") in result.stderr
    assert "opam install --switch=grammary" in result.stderr


def test_missing_tool_in_dedicated_switch_is_rejected(fake: dict) -> None:
    """An empty grammary switch is reported by name, with the fix."""
    (fake["root"] / "grammary" / "bin").mkdir(parents=True)
    result = run_check(fake["env"])
    assert result.returncode == 1
    assert "dune is not installed in the opam switch 'grammary'" in result.stderr
    assert "found instead" not in result.stderr


def test_other_switch_name(fake: dict) -> None:
    """LTDB_OPAM_SWITCH names the dedicated switch."""
    switch_bin = fake["root"] / "mine" / "bin"
    make_tool(switch_bin, "dune")
    env = dict(fake["env"], LTDB_OPAM_SWITCH="mine")
    result = run_check(env)
    assert result.returncode == 1
    assert "grew is not installed in the opam switch 'mine'" in result.stderr


def test_selected_switch_used_when_no_dedicated_one(fake: dict) -> None:
    """Without a grammary switch the selected switch is put on PATH."""
    switch_bin = fake["root"] / "default" / "bin"
    make_tool(switch_bin, "dune")
    make_tool(switch_bin, "grew")
    result = run_check(fake["env"])
    assert result.returncode == 0, result.stderr
    assert result.stdout.split()[0] == str(switch_bin / "dune")


def test_no_tools_anywhere(fake: dict) -> None:
    """No opam and no tools: the plain 'not found' message."""
    env = dict(fake["env"], PATH="/usr/bin:/bin")
    result = run_check(env)
    assert result.returncode == 1
    assert "grew/dune not found" in result.stderr


def test_tools_already_on_path_in_two_places_only_warn(fake: dict) -> None:
    """PATH left alone: tools from two directories warn but pass."""
    one = make_tool(fake["tmp"] / "one", "dune").parent
    two = make_tool(fake["tmp"] / "two", "grew").parent
    env = dict(fake["env"], PATH=f"{one}:{two}:{fake['env']['PATH']}")
    result = run_check(env)
    assert result.returncode == 0, result.stderr
    assert "different directories" in result.stderr
