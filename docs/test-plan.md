# Test Plan

This document captures the end-to-end validation strategy for the Pre-NixOS
boot image and CLI tooling.  It enumerates prerequisites, outlines how to
prepare the environment, and lists the mandatory test suites.

## 1. Toolchain Installation

1. Run the automation helper from the repository root to provision the tooling
   used by the Codex environment:

   ```bash
   ./scripts/codex-setup.sh
   ```

   The script installs required APT packages, provisions the Python virtual
   environment in `.venv`, installs `pytest` and `pexpect`, and bootstraps the
   single-user Nix CLI. Subsequent container starts execute
   `scripts/codex-maintenance.sh`, which refreshes Python dependencies and keeps
   the Nix profile sourced automatically.
2. Install the Nix package manager following the official instructions at
   <https://nixos.org/download> if the automated setup is skipped or fails.
3. Enter the dedicated development shell that provides all runtime test
   dependencies (Python, pytest, pexpect, QEMU, and the Nix CLI):

   ```bash
   nix develop .#bootImageTest
   ```

   The `bootImageTest` shell is defined in `flake.nix` and guarantees a
   consistent toolchain across developer laptops and CI agents.
4. Ensure network access to the public Nix binary cache and source mirrors:
   `https://cache.nixos.org/` and `https://ftpmirror.gnu.org/`.  These hosts are
   required for building the boot image.

## 2. Python Unit Tests

Run the fast unit-test suite directly from the repository root:

```bash
pytest
```

This exercises the inventory, planner, network configuration, TUI rendering,
CLI behaviour, and packaging invariants.  The suite must be green before
running slower integration scenarios.

## 3. Boot Image Integration Tests

The boot image tests build the ISO with Nix, boot it inside QEMU, and validate
end-to-end storage provisioning and DHCP configuration.

The first `nix build .#bootImage --no-link` run can take several
minutes while the derivations are realised, so run it ahead of `pytest
tests/test_boot_image_vm.py` when possible. Subsequent invocations reuse the
cached derivations and complete much faster as long as the inputs remain
unchanged. When the build appears quiet, pass `--print-build-logs` to stream
its progress or inspect `/nix/var/log/nix/drvs/` with `tail -f` so you can tell
the job is still healthy.

```bash
pytest tests/test_boot_image_vm.py
```

These tests require hardware virtualisation support and may take several
minutes.  They are non-optional: failures or skips indicate inadequate testing.
Before running the suite:

1. Nothing to export: the integration tests generate their own ephemeral key
   pair per run and write it into a test site (`tests/vm/site_build.py`), which
   reaches a pure build as `--override-input site path:<dir>` (README "Site
   settings").  The former `PRE_NIXOS_ROOT_KEY` / `--impure` route is gone
   (task queue item 57).
2. The tests forward the VM's SSH port to the host and assert that `ssh -i`
   connects as `root` using the generated private key.
3. Confirm the boot environment exposes the storage tooling by running
   `command -v disko` inside the VM; the automated tests assert the command is
   available so provisioning never begins without the required binary.

Inspect the generated serial console log (stored under
`/tmp/pytest-of-*/boot-image-logs/serial.log`) when debugging regressions.
Pass `--boot-image-debug` to `pytest` to keep the VM alive after a test failure
and drop into an interactive console (`Ctrl-]` to exit) before teardown.  The
harness transcript records the debug session boundaries for later analysis.

## 4. Manual Smoke Tests (optional but recommended)

For additional assurance before releases:

1. Boot the generated ISO on representative bare-metal hardware.
2. Confirm the `pre-nixos` CLI detects disks, produces a plan, applies it with
   `disko`, and that the resulting layout matches expectations.
3. Verify SSH access using the embedded public key and ensure the primary NIC is
   renamed to `lan` with an IPv4 lease.

## 5. Reporting

Record the outcome of each run (command, date, tester, result, and any
observations) in `docs/test-reports/`.  Link CI job URLs where applicable so the
history of test executions remains auditable.

## 6. Continuous Integration

Tests run in three tiers, by cost:

| Tier | What | Where | Cost |
|---|---|---|---|
| 1 | Unit tests (`pytest -m "not vm"`) on Python 3.10 (the declared minimum) and 3.13 (the image's); strict `mypy` over the modules listed in `pyproject.toml`, targeting 3.10; `nix flake check` (evaluates the x86 ISO and both configurations, builds the cheap checks); the checks evaluated again under a site override (`scripts/eval_checks.py`); and evaluation of the AArch64 SD image | `.github/workflows/ci.yml`, on every push to `main` and every pull request | minutes |
| 2 | x86 VM tests (`pytest -m "vm and not aarch64"`), under KVM | `.github/workflows/vm.yml` on `ubuntu-24.04` | 25 min (2026-12-02, ISO build included; 16 tests) |
| 3 | AArch64 SD image, built natively, and its VM tests (`pytest -m "vm and aarch64"`), under TCG (the ARM runners have no KVM) | `.github/workflows/vm.yml` on `ubuntu-24.04-arm` | 13 min (2026-12-02, native SD build included; 5 tests) |

Tiers 2 and 3 (task queue item 18; design `plans/2026-12-02T122632Z-ci-tiers-2-3-design.md`; R-Q2):
- **When:** on pull requests that touch what goes into an image or its tests (the workflow's `paths`), and weekly on `main`. The weekly run skips a commit a weekly run already passed (`scripts/vm_tier_gate.py`): every input is pinned in git, so an unchanged commit is an unchanged configuration (user, 2026-12-02).
- **Blocking:** a red VM tier blocks merging, as tier 1 does (user, 2026-12-02).
- **Markers:** the AArch64 modules carry the `aarch64` marker; `tests/test_ci_vm_tiers.py` checks that every VM test is in exactly one tier.
- **Logs:** on failure, the workflow uploads `notes/*-vm-run` as an artifact.
- **KVM:** QEMU gets `-accel kvm -accel tcg` (`tests/vm/fixtures.py`, `qemu_common_args`): KVM where available, TCG elsewhere. Two exceptions run on TCG only:
  - the AArch64 machine, whose named CPU model (`cortex-a72`) KVM on ARM rejects;
  - any VM with a disk behind the emulated LSI HBA (`mptsas1068`). Under KVM its boot stalled after the initrd loaded; under TCG it passes, on the same runner (2026-12-02).
- **Runners** (probe, 2026-12-02): 4 CPUs, 15 GiB RAM, 85–106 GB free disk. Free for this public repository.

Run the tier-1 checks locally before pushing. `mypy` comes from `requirements-dev.txt`, which `scripts/codex-setup.sh` installs into `.venv`; the Nix dev shells do not provide it, because nixpkgs' mypy is a different version.

```bash
python -m pip install -r requirements-dev.txt   # once
python -m pytest -m "not vm" tests
mypy
nix flake check -L
scripts/eval_checks.py --override-input site path:./nix/site-default
nix eval --raw .#packages.aarch64-linux.bootImageSd.drvPath
```

`scripts/eval_checks.py` evaluates every check without building (task queue item 58). With an input overridden, Nix gives the flake no git revision, as in the README's site build; CI runs it so, because its own `nix flake check` always has one.

**Strict typing is a ratchet.** When a module becomes clean under `mypy --strict`, add it to `[tool.mypy] files`, and never remove one.
