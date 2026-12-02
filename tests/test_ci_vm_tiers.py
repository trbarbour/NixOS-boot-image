"""CI tiers 2 and 3: the VM tests on GitHub Actions (task queue item 18;
design plans/2026-12-02T122632Z-ci-tiers-2-3-design.md; reqs R-Q2).

User decisions (2026-12-02): the VM tiers run on pull requests that touch
what goes into an image or its tests, and weekly on ``main``.  The weekly run
skips a commit that already passed a weekly run.  A red VM tier blocks
merging.

Tier 2 (x86, KVM on ``ubuntu-24.04``) runs ``-m "vm and not aarch64"``;
tier 3 (native AArch64 on ``ubuntu-24.04-arm``) runs ``-m "vm and aarch64"``.
"""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path
from typing import Any, Dict, List, Set

import pytest

from scripts import vm_tier_gate
from tests.vm.fixtures import qemu_base_command
from tests.vm.machines import Aarch64System, aarch64_machine, x86_machine

REPO = Path(__file__).resolve().parents[1]
WORKFLOW = REPO / ".github" / "workflows" / "vm.yml"
AARCH64_FIXTURES = ("aarch64_boot_image_build", "aarch64_sd_card", "aarch64_boot_image_vm")
IMAGE_PATHS = ("pre_nixos/**", "modules/**", "nix/**", "flake.nix", "flake.lock", "tests/vm/**", "pyproject.toml")


def _collect(expression: str) -> Set[str]:
    result = subprocess.run(
        [sys.executable, "-m", "pytest", "--collect-only", "-q", "-m", expression, "tests/vm"],
        cwd=REPO, capture_output=True, text=True,
    )
    assert result.returncode in (0, 5), result.stdout + result.stderr  # 5: nothing selected
    return {line for line in result.stdout.splitlines() if "::" in line}


def test_every_vm_test_is_in_exactly_one_tier() -> None:
    every = _collect("vm")
    arm = _collect("vm and aarch64")
    x86 = _collect("vm and not aarch64")
    assert arm and x86, (arm, x86)
    assert arm | x86 == every and not arm & x86
    # A module is AArch64 exactly when it uses the AArch64 fixtures.
    aarch64_modules = {
        f"tests/vm/{p.name}" for p in (REPO / "tests" / "vm").glob("test_*.py")
        if any(name in p.read_text(encoding="utf-8") for name in AARCH64_FIXTURES) and not p.name.endswith("_unit.py")
    }
    assert {node.split("::")[0] for node in arm} == aarch64_modules


def _accelerators(cmd: List[str]) -> List[str]:
    return [cmd[i + 1] for i, arg in enumerate(cmd) if arg == "-accel"]


def test_x86_asks_for_kvm_then_tcg(tmp_path: Path) -> None:
    """D3: KVM where the host has it (CI x86), TCG elsewhere, from one
    command line (verified: QEMU falls back without KVM)."""

    machine = x86_machine("qemu-system-x86_64", tmp_path / "image.iso", None, 300)
    assert _accelerators(qemu_base_command(machine)) == ["kvm", "tcg"]


def test_aarch64_stays_on_tcg(tmp_path: Path) -> None:
    """Codex on #367: the AArch64 machine pins -cpu cortex-a72, a named model
    QEMU rejects under KVM on ARM, and a failed vCPU initialisation does not
    fall back to TCG.  So that machine asks for TCG only."""

    top = tmp_path / "system"
    top.mkdir()
    (top / "kernel-params").write_text("console=ttyAMA0\n")
    machine = aarch64_machine("qemu-system-aarch64", Aarch64System(top), tmp_path / "sd.img")
    assert "cortex-a72" in machine.platform_args
    assert _accelerators(qemu_base_command(machine)) == ["tcg"]


def _workflow() -> str:
    return WORKFLOW.read_text(encoding="utf-8")


def test_the_workflow_runs_each_tier_on_its_runner() -> None:
    """Each matrix entry pairs a runner with its tier's selection, and the
    job runs pytest with that selection on that runner."""

    text = _workflow()
    entries = {}
    for block in text.split("          - name: ")[1:]:
        fields = dict(
            line.strip().split(": ", 1) for line in block.splitlines()[1:5] if ": " in line
        )
        entries[fields["runner"]] = fields["select"]
    assert entries == {"ubuntu-24.04": "vm and not aarch64", "ubuntu-24.04-arm": "vm and aarch64"}, entries
    assert "runs-on: ${{ matrix.runner }}" in text
    assert 'python -m pytest -m "${{ matrix.select }}" -v tests/vm' in text


def test_the_workflow_runs_on_image_relevant_pull_requests_and_weekly() -> None:
    text = _workflow()
    on = text[text.index("\non:") : text.index("\npermissions:")]
    assert "pull_request:" in on and "schedule:" in on and "workflow_dispatch:" in on
    for path in IMAGE_PATHS:
        assert f'- "{path}"' in on, path
    assert "push:" not in on  # the PR run already tested the merge result


def test_the_weekly_run_is_gated() -> None:
    text = _workflow()
    assert "scripts/vm_tier_gate.py" in text
    assert "needs: gate" in text and "needs.gate.outputs.run == 'true'" in text


def test_the_workflow_uploads_the_vm_logs_on_failure() -> None:
    text = _workflow()
    assert "if: failure()" in text and "notes/*-vm-run" in text


def _run(event: str, sha: str, conclusion: str = "success") -> Dict[str, Any]:
    return {"event": event, "head_sha": sha, "conclusion": conclusion}


@pytest.mark.parametrize(
    "event,runs,expected",
    [
        ("pull_request", [_run("schedule", "a")], True),
        ("workflow_dispatch", [_run("schedule", "a")], True),
        ("schedule", [], True),
        ("schedule", [_run("schedule", "b")], True),           # main moved on
        ("schedule", [_run("schedule", "a")], False),          # unchanged since a passing weekly run
        ("schedule", [_run("schedule", "a", "failure")], True),  # the last one failed: test again
        ("schedule", [_run("pull_request", "a")], True),       # only weekly runs count
    ],
)
def test_the_gate_skips_only_an_unchanged_weekly_run(event: str, runs: List[Dict[str, Any]], expected: bool) -> None:
    assert vm_tier_gate.should_run(event, "a", runs) is expected


def test_the_gate_writes_its_decision(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    out = tmp_path / "github_output"
    monkeypatch.setenv("GITHUB_OUTPUT", str(out))
    monkeypatch.setattr(vm_tier_gate, "fetch_runs", lambda repository, workflow, branch, token: [_run("schedule", "a")])
    code = vm_tier_gate.main(["--event", "schedule", "--sha", "a", "--repository", "o/r",
                              "--workflow", "vm.yml", "--branch", "main"])
    assert code == 0
    assert out.read_text() == "run=false\n"


def test_every_vm_qemu_command_uses_the_common_arguments() -> None:
    """KVM reaches every VM (DRY): only tests/vm/fixtures.py spells the
    common QEMU arguments; test_installed_system_vm.py had its own copy."""

    import ast

    spelled = []
    for path in sorted((REPO / "tests" / "vm").glob("*.py")):
        if path.name == "fixtures.py":
            continue
        for node in ast.walk(ast.parse(path.read_text(encoding="utf-8"))):
            if isinstance(node, ast.Constant) and node.value == "-no-reboot":
                spelled.append(f"{path.name}:{node.lineno}")
    assert spelled == []


def test_the_workflow_installs_the_qemu_rom_files() -> None:
    """Tier 3's second CI run (2026-12-02): every VM stopped with 'failed to
    find romfile "efi-virtio.rom"'.  Ubuntu ships the virtio NIC's ROM in
    ipxe-qemu, which qemu-system-* only recommends, and the workflow installs
    with --no-install-recommends (dpkg -S efi-virtio.rom: ipxe-qemu)."""

    install = next(line for line in _workflow().splitlines() if "apt-get install" in line)
    assert "--no-install-recommends" in install and "ipxe-qemu" in install.split(), install
