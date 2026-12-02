"""Shared fixtures and configuration helpers for VM-based tests.

This module is the landing zone for code extracted from
``tests/test_boot_image_vm.py``. It hosts tool/host probes, boot-image build
helpers, SSH key generation, and storage for common constants.
"""

from __future__ import annotations
import dataclasses
import datetime
import importlib.util
import json
import os
import socket
import subprocess
import shutil
import time
from dataclasses import dataclass
from pathlib import Path
from types import ModuleType
from typing import TYPE_CHECKING, Any, Callable, Dict, Iterator, List, Optional, Sequence, Set

import pytest

from scripts.nix_git_inputs import nix_command
from tests.vm import disk_space, site_build
from tests.root_password_data import TEST_ROOT_PASSWORD_HASH
from tests.vm.boot_medium import UsbStick, make_usb_stick
from tests.vm.machines import KVM_THEN_TCG, Machine, x86_machine
from tests.vm.qmp import allocate_qmp_socket_path
from tests.vm.scsi_disks import Bus, ScsiDisk, accelerators_for, scsi_disk_args
from tests.vm.metadata import (
    append_run_ledger_entry,
    record_run_timings,
    write_boot_image_metadata,
)

if TYPE_CHECKING:  # pragma: no cover - type checking only
    import pexpect

    from tests.vm.controller import BootImageVM
    from tests.vm.late_disk import LateDiskPlugger

DEFAULT_SPAWN_TIMEOUT = 900
DEFAULT_LOGIN_TIMEOUT = 300
REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_LEDGER_PATH = REPO_ROOT / "notes" / "vm-run-ledger.jsonl"
ADDITIONAL_DISK_SIZES_BYTES = (
    # Pre-nixos groups disks of approximately the same size into arrays (see
    # automated-pre-nixos-reqs.md). Keep the auxiliary disks the same size so
    # the residue scenario can build a balanced array, but size them smaller
    # than the 4 GiB primary disk so pre-nixos does not merge all three.
    # The auxiliary bucket must stay below the size of the boot disk so the
    # latter remains the primary installation target.
    1536 * 1024 * 1024,
    1536 * 1024 * 1024,
)


@dataclass(frozen=True)
class SSHKeyPair:
    """Filesystem paths for a generated SSH key pair."""

    private_key: Path
    public_key: Path


@dataclass(frozen=True)
class BootImageBuild:
    """Metadata describing the built boot image artifact."""

    iso_path: Path
    store_path: Path
    deriver: Optional[str]
    nar_hash: Optional[str]
    root_key_fingerprint: str
    build_duration_seconds: Optional[float] = None


@dataclass
class RunTimings:
    """Wall-clock measurements captured during a VM integration test run."""

    build_seconds: Optional[float] = None
    boot_to_login_seconds: Optional[float] = None
    boot_to_ssh_seconds: Optional[float] = None
    total_seconds: Optional[float] = None
    started_at: Optional[datetime.datetime] = None
    completed_at: Optional[datetime.datetime] = None

    def to_metadata(self) -> Dict[str, object]:
        timings: Dict[str, object] = {}
        if self.started_at:
            timings["start"] = self.started_at.isoformat()
        if self.completed_at:
            timings["end"] = self.completed_at.isoformat()
        if self.build_seconds is not None:
            timings["build_seconds"] = round(self.build_seconds, 3)
        if self.boot_to_login_seconds is not None:
            timings["boot_to_login_seconds"] = round(self.boot_to_login_seconds, 3)
        if self.boot_to_ssh_seconds is not None:
            timings["boot_to_ssh_seconds"] = round(self.boot_to_ssh_seconds, 3)
        if self.total_seconds is not None:
            timings["total_seconds"] = round(self.total_seconds, 3)
        return timings


def _read_timeout_env(name: str, default: int) -> int:
    """Return a positive integer timeout configured via environment variable.

    The defaults are intentionally generous to avoid conflating slow boots with
    test hangs. Values are validated so that misconfiguration surfaces as an
    explicit error rather than silently disabling coverage.
    """

    value = os.environ.get(name)
    if value is None:
        return default
    try:
        parsed = int(value)
    except ValueError as exc:  # pragma: no cover - defensive configuration guard
        raise ValueError(f"{name} must be an integer value") from exc
    if parsed <= 0:  # pragma: no cover - defensive configuration guard
        raise ValueError(f"{name} must be greater than zero")
    return parsed


VM_SPAWN_TIMEOUT: int = _read_timeout_env("BOOT_IMAGE_VM_SPAWN_TIMEOUT", DEFAULT_SPAWN_TIMEOUT)
VM_LOGIN_TIMEOUT: int = _read_timeout_env("BOOT_IMAGE_VM_LOGIN_TIMEOUT", DEFAULT_LOGIN_TIMEOUT)


def _resolve_ledger_path() -> Optional[Path]:
    disabled = os.environ.get("BOOT_IMAGE_VM_DISABLE_LEDGER", "").strip().lower()
    if disabled in {"1", "true", "yes"}:
        return None
    override = os.environ.get("BOOT_IMAGE_VM_LEDGER_PATH")
    if override:
        return Path(override)
    return DEFAULT_LEDGER_PATH


def _build_run_log_directory(now: Optional[datetime.datetime] = None) -> Path:
    """Create and return the log directory for the current VM run.

    Logs are stored under ``notes/`` by default so artifacts persist across
    sessions without manual copying. Set ``BOOT_IMAGE_VM_LOG_ROOT`` to override
    the base directory (e.g., to keep logs on a scratch volume).
    """

    base = Path(os.environ.get("BOOT_IMAGE_VM_LOG_ROOT", REPO_ROOT / "notes"))
    timestamp = (now or datetime.datetime.now(datetime.timezone.utc)).strftime(
        "%Y-%m-%dT%H%M%SZ"
    )
    run_root = base / f"{timestamp}-vm-run"
    log_dir = run_root / "logs"
    log_dir.mkdir(parents=True, exist_ok=True)
    return log_dir


def _require_executable(executable: str) -> str:
    """Ensure an executable exists in ``PATH`` and fail fast when missing."""

    path: Optional[str] = shutil.which(executable)
    if path is None:
        pytest.fail(
            f"required executable '{executable}' is not available in PATH; "
            "VM tests must report missing tools as failures"
        )
    return path


def probe_qemu_version(executable: str) -> Optional[str]:
    """Return the first line of ``qemu --version`` output when available."""

    try:
        result = subprocess.run(
            [executable, "--version"],
            check=True,
            capture_output=True,
            text=True,
        )
    except (subprocess.CalledProcessError, OSError):
        return None
    output = (result.stdout or "").strip()
    if not output:
        output = (result.stderr or "").strip()
    if not output:
        return None
    return output.splitlines()[0]


@pytest.fixture(scope="session")
def _pexpect() -> ModuleType:
    if importlib.util.find_spec("pexpect") is None:  # pragma: no cover - env specific
        pytest.skip("pexpect is required for VM integration tests")

    import pexpect as module

    return module


@pytest.fixture(scope="session")
def nix_executable() -> str:
    return _require_executable("nix")


@pytest.fixture(scope="session")
def qemu_executable() -> str:
    return _require_executable("qemu-system-x86_64")


@pytest.fixture(scope="session")
def ssh_keygen_executable() -> str:
    return _require_executable("ssh-keygen")


@pytest.fixture(scope="session")
def ssh_executable() -> str:
    return _require_executable("ssh")


@pytest.fixture(scope="session")
def boot_ssh_key_pair(
    tmp_path_factory: pytest.TempPathFactory,
    ssh_keygen_executable: str,
) -> SSHKeyPair:
    key_dir = tmp_path_factory.mktemp("boot-image-ssh-key")
    private_key = key_dir / "id_ed25519"
    public_key = key_dir / "id_ed25519.pub"
    subprocess.run(
        [
            ssh_keygen_executable,
            "-t",
            "ed25519",
            "-N",
            "",
            "-C",
            "boot-image-vm-test",
            "-f",
            str(private_key),
        ],
        check=True,
        capture_output=True,
        text=True,
    )
    return SSHKeyPair(private_key=private_key, public_key=public_key)


def allocate_ssh_forward_port() -> int:
    """Return an available TCP port for SSH port-forwarding.

    The port is selected by binding to port 0 on ``127.0.0.1`` and releasing the
    socket immediately. Each VM launch should call this helper so concurrent
    session-scoped fixtures do not contend for a shared port.
    """

    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    assert isinstance(port, int), port
    return port


def resolve_iso_path(store_path: Path) -> Path:
    if store_path.is_file() and store_path.suffix == ".iso":
        return store_path
    iso_candidates = sorted(store_path.rglob("*.iso"))
    if not iso_candidates:
        raise AssertionError(
            f"no ISO images found under {store_path}; nix output was {store_path}"
        )
    if len(iso_candidates) > 1:
        raise AssertionError(
            "multiple ISO images discovered; unable to determine boot image uniquely: "
            + ", ".join(str(candidate) for candidate in iso_candidates)
        )
    return iso_candidates[0]


@dataclass(frozen=True)
class BuiltArtifact:
    """A boot image store path with the metadata the run records need."""

    store_path: Path
    deriver: Optional[str]
    nar_hash: Optional[str]
    root_key_fingerprint: str
    build_duration_seconds: float


BUILD_ERROR_TAIL_LINES = 60


def _tail(text: str, lines: int) -> str:
    return "\n".join(text.splitlines()[-lines:])


# Every image built in this pytest session: the session-scoped build fixtures
# cache their results, and --no-link leaves them unrooted, so one build's
# cleanup must not delete another's (Codex on #349).
_SESSION_IMAGES: Set[Path] = set()


def _delete_stale_images(nix_executable: str, *, keep: Path) -> None:
    """Item 38: drop this repository's older, unreferenced images from the store.

    Each run builds a ~1.5 GB image that stays until a GC; set
    ``PRE_NIXOS_VM_KEEP_IMAGES=1`` to keep them (e.g. to compare two builds).
    """

    _SESSION_IMAGES.add(keep)
    if os.environ.get(disk_space.KEEP_IMAGES_ENV):
        return
    sibling = Path(nix_executable).with_name("nix-store")
    nix_store = str(sibling) if sibling.exists() else "nix-store"
    deleted = disk_space.delete_stale_images(nix_store, keep=set(_SESSION_IMAGES))
    if deleted:
        print(f"Deleted {len(deleted)} older image(s) from the Nix store: " + ", ".join(p.name for p in deleted))


def build_boot_artifact(
    nix_executable: str,
    attribute: str,
    key_pair: SSHKeyPair,
    ssh_keygen_executable: str,
) -> BuiltArtifact:
    """``nix build`` a boot image flake attribute from a test site.

    The site (README "Site settings") holds the test root key and the test
    hashed root password (reqs R-A1), and reaches the build purely, as
    ``--override-input site path:<dir>``.
    """

    site_dir = site_build.write_test_site(
        key_pair.public_key.parent / "site",
        key_pair.public_key,
        root_hashed_password=TEST_ROOT_PASSWORD_HASH,
    )
    build_started = time.perf_counter()
    result = subprocess.run(
        nix_command(nix_executable, site_build.build_args(attribute, site_dir)),
        cwd=REPO_ROOT,
        check=False,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        # Item 37: Nix's own error is the useful part, not the command.
        raise AssertionError(
            f"nix build {attribute} failed with exit status {result.returncode};"
            f" last {BUILD_ERROR_TAIL_LINES} lines of its stderr:\n"
            + _tail(result.stderr, BUILD_ERROR_TAIL_LINES)
        )
    build_duration = time.perf_counter() - build_started
    paths = [line.strip() for line in result.stdout.splitlines() if line.strip()]
    if not paths:
        raise AssertionError(f"nix build {attribute} did not return a store path")
    store_path = Path(paths[-1])
    _delete_stale_images(nix_executable, keep=store_path)

    info_proc = subprocess.run(
        [nix_executable, "path-info", "--json", str(store_path)],
        check=True,
        capture_output=True,
        text=True,
    )
    deriver: Optional[str] = None
    nar_hash: Optional[str] = None
    info_text = info_proc.stdout.strip()
    if info_text:
        info_json = json.loads(info_text)
        if isinstance(info_json, list):
            info_entries: List[Dict[str, str]] = info_json
        elif isinstance(info_json, dict):
            info_entries = [value for value in info_json.values() if isinstance(value, dict)]
        else:
            info_entries = []

        if info_entries:
            entry = info_entries[0]
            deriver = entry.get("deriver")
            nar_hash = entry.get("narHash")

    fingerprint_proc = subprocess.run(
        [ssh_keygen_executable, "-lf", str(key_pair.public_key)],
        check=True,
        capture_output=True,
        text=True,
    )
    fingerprint_lines = [
        line.strip() for line in fingerprint_proc.stdout.splitlines() if line.strip()
    ]
    return BuiltArtifact(
        store_path=store_path,
        deriver=deriver,
        nar_hash=nar_hash,
        root_key_fingerprint=fingerprint_lines[0] if fingerprint_lines else "",
        build_duration_seconds=build_duration,
    )


@pytest.fixture(scope="session")
def boot_image_build(
    nix_executable: str,
    boot_ssh_key_pair: SSHKeyPair,
    ssh_keygen_executable: str,
) -> BootImageBuild:
    built = build_boot_artifact(
        nix_executable, ".#bootImage", boot_ssh_key_pair, ssh_keygen_executable
    )
    return BootImageBuild(
        iso_path=resolve_iso_path(built.store_path),
        store_path=built.store_path,
        deriver=built.deriver,
        nar_hash=built.nar_hash,
        root_key_fingerprint=built.root_key_fingerprint,
        build_duration_seconds=built.build_duration_seconds,
    )


@pytest.fixture(scope="session")
def boot_image_iso(boot_image_build: BootImageBuild) -> Path:
    return boot_image_build.iso_path


def _create_disk_image(
    tmp_path_factory: pytest.TempPathFactory,
    *,
    prefix: str,
    size_bytes: int,
) -> Path:
    disk_dir = tmp_path_factory.mktemp(prefix)
    disk_path = disk_dir / "disk.img"
    with disk_path.open("wb") as handle:
        handle.truncate(size_bytes)
    return disk_path


@pytest.fixture(scope="session")
def vm_disk_image_factory(
    tmp_path_factory: pytest.TempPathFactory,
) -> Callable[..., Path]:
    def _factory(
        *,
        size_bytes: int = 4 * 1024 * 1024 * 1024,
        prefix: str = "boot-image-disk",
    ) -> Path:
        return _create_disk_image(
            tmp_path_factory, prefix=prefix, size_bytes=size_bytes
        )

    return _factory


@pytest.fixture(scope="module")
def vm_additional_disks(tmp_path_factory: pytest.TempPathFactory) -> Iterator[List[Path]]:
    disks: List[Path] = []
    for index, size_bytes in enumerate(ADDITIONAL_DISK_SIZES_BYTES):
        disk_dir = tmp_path_factory.mktemp(f"boot-image-disk{index + 1}")
        disk_path = disk_dir / "disk.img"
        with disk_path.open("wb") as handle:
            handle.truncate(size_bytes)
        disks.append(disk_path)
    try:
        yield disks
    finally:
        _remove_disk_images(disks)


def _free_gib(path: Path) -> float:
    """Free space on ``path``'s filesystem (queue item 10: see exhaustion early)."""

    return shutil.disk_usage(path).free / 1024**3


def _remove_disk_images(paths: Sequence[Path]) -> None:
    """Delete a module's disk images once its VM is down.

    VM fixtures are module-scoped so that only one VM and its disks exist at a
    time: with session scope every VM's images lived until the end of the run
    and exhausted the session's disk allowance (2026-10-19, RAID resync).
    """

    for path in paths:
        path.unlink(missing_ok=True)


def _low_space_handler(vm: Any, child: Any, log: Callable[[str], None]) -> Callable[[int], None]:
    """Item 38: stop QEMU before an ENOSPC corrupts the run, and say why.

    QEMU is stopped whatever happens to the log line, which can itself fail
    with ENOSPC (Codex on #349).
    """

    def on_low(free: int) -> None:
        reason = (
            f"the disk allowance ran low ({free / disk_space.GIB:.1f} GiB free, below the"
            f" {disk_space.floor_bytes() / disk_space.GIB:.1f} GiB floor); QEMU was stopped"
            f" (see {disk_space.FLOOR_ENV})"
        )
        vm.abort_reason = reason
        try:
            log(reason)
        except OSError:
            pass
        finally:
            child.terminate(force=True)

    return on_low


def qemu_common_args(accelerators: Sequence[str] = KVM_THEN_TCG) -> List[str]:
    """Every VM's QEMU arguments: accelerators, 2 GiB, 2 CPUs, no display,
    no reboot.

    One ``-accel`` per accelerator: QEMU takes the first that works, so
    ``kvm, tcg`` gives KVM where the host has it (CI's x86 runners) and TCG
    elsewhere (verified 2026-12-02: without /dev/kvm both emulators start,
    "kvm support: disabled" / "not compiled"; task queue item 18, design
    D3).  A machine with a named ARM CPU model asks for TCG only
    (``tests.vm.machines.TCG_ONLY``)."""

    return [
        *(arg for accelerator in accelerators for arg in ("-accel", accelerator)),
        "-m",
        "2048",
        "-smp",
        "2",
        "-display",
        "none",
        "-no-reboot",
    ]


def qemu_base_command(machine: Machine) -> List[str]:
    """QEMU with the machine and the common arguments, serial on stdio."""

    return [machine.executable, *qemu_common_args(machine.accelerators), "-serial", "stdio", *machine.platform_args]


def _launch_boot_image_vm(
    *,
    _pexpect: ModuleType,
    machine: Machine,
    boot_image_build: BootImageBuild,
    vm_disk_image: Optional[Path],
    extra_disks: List[Path],
    ssh_executable: str,
    request: pytest.FixtureRequest,
    log_dir: Optional[Path] = None,
    scsi_disks: Sequence[ScsiDisk] = (),
    before_login: Optional[Callable[[Path, Path], None]] = None,
) -> Iterator["BootImageVM"]:
    from tests.vm.controller import BootImageVM

    log_dir = log_dir or _build_run_log_directory()
    ssh_forward_port = allocate_ssh_forward_port()
    log_path = log_dir / "serial.log"
    harness_log_path = log_dir / "harness.log"
    metadata_path = log_dir / "metadata.json"
    ledger_path = _resolve_ledger_path()
    harness_log_path.write_text("", encoding="utf-8")
    log_handle = log_path.open("w", encoding="utf-8")
    invocation_params = getattr(request.config, "invocation_params", None)
    invocation_args = (
        list(invocation_params.args)
        if invocation_params and invocation_params.args is not None
        else []
    )

    qmp_socket = allocate_qmp_socket_path()
    run_timings = RunTimings(
        build_seconds=boot_image_build.build_duration_seconds,
        started_at=datetime.datetime.now(datetime.timezone.utc),
    )

    machine = dataclasses.replace(
        machine, accelerators=accelerators_for(scsi_disks, machine.accelerators)
    )
    cmd = qemu_base_command(machine)
    if vm_disk_image is not None:
        cmd.extend(["-drive", f"file={vm_disk_image},if=virtio,format=raw"])
    cmd.extend(scsi_disk_args(scsi_disks))
    for disk_path in extra_disks:
        cmd.extend(["-drive", f"file={disk_path},if=virtio,format=raw"])
    cmd.extend(
        [
            "-qmp",
            f"unix:{qmp_socket},server=on,wait=off",
            "-device",
            "virtio-rng-pci",
            "-netdev",
            f"user,id=net0,hostfwd=tcp:127.0.0.1:{ssh_forward_port}-:22",
            "-device",
            "virtio-net-pci,netdev=net0",
        ]
    )
    qemu_version = probe_qemu_version(machine.executable)
    write_boot_image_metadata(
        metadata_path,
        artifact=boot_image_build,
        harness_log=harness_log_path,
        serial_log=log_path,
        qemu_command=cmd,
        qemu_version=qemu_version,
        disk_image=vm_disk_image,
        extra_disks=[*extra_disks, *(d.path for d in scsi_disks)],
        ssh_host="127.0.0.1",
        ssh_port=ssh_forward_port,
        ssh_executable=ssh_executable,
        run_timings=run_timings,
    )
    record_run_timings(metadata_path, run_timings=run_timings)

    # Item 38: refuse to start a VM that would run out of disk halfway; check
    # the logs' filesystem and every VM disk's (Codex on #349).
    watched = [
        log_dir,
        *(path.parent for path in [vm_disk_image, *extra_disks] if path is not None),
        *(disk.path.parent for disk in scsi_disks),
    ]
    disk_space.require_free_space(
        watched, minimum_bytes=disk_space.min_free_bytes(), purpose="starting a VM"
    )
    child: pexpect.spawn[str] = _pexpect.spawn(
        cmd[0],
        cmd[1:],
        encoding="utf-8",
        codec_errors="ignore",
        timeout=VM_SPAWN_TIMEOUT,
    )
    child.logfile = log_handle
    if before_login is not None:
        # Called with the serial log and the QMP socket, while the VM boots
        # and before the controller logs in (item 50: a disk plugged late).
        before_login(log_path, qmp_socket)
    debug_enabled = bool(request.config.getoption("boot_image_debug"))
    initial_failures = request.session.testsfailed
    vm: Optional[BootImageVM] = None
    debug_session_started = False
    total_started_at = time.perf_counter()
    boot_started_at = total_started_at
    run_outcome = "unknown"

    def _log_debug(message: str) -> None:
        timestamp = datetime.datetime.now(datetime.timezone.utc).isoformat()
        with harness_log_path.open("a", encoding="utf-8") as handle:
            handle.write(f"[{timestamp}] {message}\n")

    _log_debug(f"Disk free at VM start: {_free_gib(log_dir):.1f} GiB")
    guard: Optional[disk_space.FreeSpaceGuard] = None
    try:
        vm = BootImageVM(
            child=child,
            log_path=log_path,
            harness_log_path=harness_log_path,
            metadata_path=metadata_path,
            ssh_port=ssh_forward_port,
            ssh_host="127.0.0.1",
            ssh_executable=ssh_executable,
            artifact=boot_image_build,
            qemu_version=qemu_version,
            qemu_command=tuple(cmd),
            disk_image=vm_disk_image,
            run_timings=run_timings,
            boot_started_at=boot_started_at,
            qmp_socket=qmp_socket,
            login_timeout=machine.login_timeout,
        )
        record_run_timings(metadata_path, run_timings=run_timings)
        guard = disk_space.FreeSpaceGuard(
            watched, disk_space.floor_bytes(), _low_space_handler(vm, child, _log_debug)
        )
        guard.start()
        try:
            yield vm
            run_outcome = (
                "failed"
                if request.session.testsfailed > initial_failures
                else "passed"
            )
        finally:
            should_debug = debug_enabled and (
                request.session.testsfailed > initial_failures
            )
            if should_debug and not debug_session_started:
                vm.interact()
                debug_session_started = True
    except Exception:
        if debug_enabled and not debug_session_started:
            if vm is not None:
                vm.interact()
            else:
                _log_debug(
                    "Entering interactive debug session (setup failure)"
                )
                try:
                    child.interact(escape_character=chr(29))
                finally:
                    _log_debug("Exited interactive debug session")
            debug_session_started = True
        run_outcome = "error"
        raise
    finally:
        if guard is not None:
            guard.stop()
        _log_debug(f"Disk free at VM teardown: {_free_gib(log_dir):.1f} GiB")
        run_timings.total_seconds = time.perf_counter() - total_started_at
        run_timings.completed_at = datetime.datetime.now(datetime.timezone.utc)
        record_run_timings(metadata_path, run_timings=run_timings)
        if vm is not None and run_outcome != "passed":
            try:
                vm.collect_base_diagnostics()
            except Exception:
                _log_debug(
                    "Failed to collect base diagnostics during teardown; continuing"
                )
        if ledger_path is not None:
            try:
                append_run_ledger_entry(
                    ledger_path,
                    metadata_path=metadata_path,
                    run_timings=run_timings,
                    harness_log=harness_log_path,
                    serial_log=log_path,
                    qemu_command=cmd,
                    qemu_version=qemu_version,
                    ssh_host="127.0.0.1",
                    ssh_port=ssh_forward_port,
                    invocation_args=invocation_args,
                    spawn_timeout=VM_SPAWN_TIMEOUT,
                    login_timeout=machine.login_timeout,
                    outcome=run_outcome,
                )
            except Exception:
                # Recording the ledger should never fail the test run.
                _log_debug(
                    "Failed to append VM run entry to the ledger; continuing",
                )
        if vm is not None:
            vm.shutdown()
        else:
            try:
                child.close(force=True)
            except Exception:
                pass
        log_handle.close()
        shutil.rmtree(qmp_socket.parent, ignore_errors=True)


@pytest.fixture(scope="module")
def boot_image_vm(
    _pexpect: ModuleType,
    qemu_executable: str,
    boot_image_build: BootImageBuild,
    vm_disk_image_factory: Callable[..., Path],
    ssh_executable: str,
    request: pytest.FixtureRequest,
) -> Iterator["BootImageVM"]:
    vm_disk_image = vm_disk_image_factory(prefix="boot-image-disk-primary")
    try:
        yield from _launch_boot_image_vm(
            _pexpect=_pexpect,
            machine=x86_machine(qemu_executable, boot_image_build.iso_path, None, VM_LOGIN_TIMEOUT),
            boot_image_build=boot_image_build,
            vm_disk_image=vm_disk_image,
            extra_disks=[],
            ssh_executable=ssh_executable,
            request=request,
        )
    finally:
        _remove_disk_images([vm_disk_image])


@pytest.fixture(scope="module")
def boot_image_vm_for_hotplug(
    _pexpect: ModuleType,
    qemu_executable: str,
    boot_image_build: BootImageBuild,
    vm_disk_image_factory: Callable[..., Path],
    ssh_executable: str,
    request: pytest.FixtureRequest,
) -> Iterator["BootImageVM"]:
    """A VM booted with only its primary disk; attach more via ``hotplug_disk``.

    The boot-time ``pre-nixos`` run provisions every disk it can see, so disks
    a scenario must control (e.g. ``vm_additional_disks``) are hot-plugged
    only after that run has finished.
    """

    vm_disk_image = vm_disk_image_factory(prefix="boot-image-disk-primary-hotplug")
    try:
        yield from _launch_boot_image_vm(
            _pexpect=_pexpect,
            machine=x86_machine(qemu_executable, boot_image_build.iso_path, None, VM_LOGIN_TIMEOUT),
            boot_image_build=boot_image_build,
            vm_disk_image=vm_disk_image,
            extra_disks=[],
            ssh_executable=ssh_executable,
            request=request,
        )
    finally:
        _remove_disk_images([vm_disk_image])


# Item 50: the late disk, distinct in size from the 4 GiB primary.
LATE_DISK_BYTES = 6 * 1024 * 1024 * 1024
LATE_DISK_SERIAL = "LATE50"
# After the console notice, before the 15 s quiet period ends; late enough
# that the wait's first inventory has been taken.
LATE_DISK_DELAY_SECONDS = 5.0


@pytest.fixture
def boot_image_vm_with_late_disk(
    _pexpect: ModuleType,
    qemu_executable: str,
    boot_image_build: BootImageBuild,
    vm_disk_image_factory: Callable[..., Path],
    ssh_executable: str,
    request: pytest.FixtureRequest,
) -> Iterator[tuple["BootImageVM", "LateDiskPlugger"]]:
    """A VM whose second disk is plugged while the boot service waits for
    the disks to settle (task queue item 50, R-D1)."""

    from pre_nixos.disk_settle import CONSOLE_NOTICE
    from tests.vm.late_disk import LateDiskPlugger
    from tests.vm.qmp import QmpClient, hotplug_virtio_disk

    primary = vm_disk_image_factory(prefix="boot-image-disk-primary-late")
    late = vm_disk_image_factory(prefix="boot-image-disk-late", size_bytes=LATE_DISK_BYTES)
    plugger: Optional[LateDiskPlugger] = None

    def start_plugger(serial_log: Path, qmp_socket: Path) -> None:
        nonlocal plugger

        def plug() -> None:
            with QmpClient(qmp_socket) as client:
                hotplug_virtio_disk(client, image=late, node_name="hp-late", serial=LATE_DISK_SERIAL)

        plugger = LateDiskPlugger(
            serial_log=serial_log, trigger=CONSOLE_NOTICE, plug=plug, delay=LATE_DISK_DELAY_SECONDS
        )
        plugger.start()

    try:
        for vm in _launch_boot_image_vm(
            _pexpect=_pexpect,
            machine=x86_machine(qemu_executable, boot_image_build.iso_path, None, VM_LOGIN_TIMEOUT),
            boot_image_build=boot_image_build,
            vm_disk_image=primary,
            extra_disks=[],
            ssh_executable=ssh_executable,
            request=request,
            before_login=start_plugger,
        ):
            assert plugger is not None
            yield vm, plugger
    finally:
        _remove_disk_images([primary, late])


@pytest.fixture(scope="module")
def usb_boot_stick(
    boot_image_build: BootImageBuild,
    tmp_path_factory: pytest.TempPathFactory,
) -> Iterator[UsbStick]:
    stick_dir = tmp_path_factory.mktemp("boot-image-usb-stick")
    stick = make_usb_stick(boot_image_build.iso_path, stick_dir / "stick.img")
    try:
        yield stick
    finally:
        _remove_disk_images([stick.path])


@pytest.fixture(scope="module")
def boot_image_vm_from_usb_stick(
    _pexpect: ModuleType,
    qemu_executable: str,
    boot_image_build: BootImageBuild,
    usb_boot_stick: UsbStick,
    vm_disk_image_factory: Callable[..., Path],
    ssh_executable: str,
    request: pytest.FixtureRequest,
) -> Iterator["BootImageVM"]:
    """A VM booted from a writable, non-removable USB stick plus one empty disk."""

    vm_disk_image = vm_disk_image_factory(prefix="boot-image-disk-usb-target")
    try:
        yield from _launch_boot_image_vm(
            _pexpect=_pexpect,
            machine=x86_machine(
                qemu_executable, boot_image_build.iso_path, usb_boot_stick, VM_LOGIN_TIMEOUT
            ),
            boot_image_build=boot_image_build,
            vm_disk_image=vm_disk_image,
            extra_disks=[],
            ssh_executable=ssh_executable,
            request=request,
        )
    finally:
        _remove_disk_images([vm_disk_image])


@pytest.fixture(scope="module")
def raid_scsi_disks(tmp_path_factory: pytest.TempPathFactory) -> Iterator[List[ScsiDisk]]:
    """An SSD plus an equal pair of HDDs: the planner mirrors the pair (RAID-1).

    The HDDs exceed twice the VM's 2 GiB of RAM, so the pair qualifies as the
    swap group (planner swap-room check, #313).
    """

    sizes = (("ssd", False, 4), ("hdda", True, 5), ("hddb", True, 5))
    disks: List[ScsiDisk] = []
    for serial, rotational, gib in sizes:
        path = _create_disk_image(
            tmp_path_factory, prefix=f"boot-image-raid-{serial}", size_bytes=gib * 1024**3
        )
        disks.append(ScsiDisk(path=path, rotational=rotational, serial=serial))
    try:
        yield disks
    finally:
        _remove_disk_images([disk.path for disk in disks])


@pytest.fixture(scope="module")
def boot_image_vm_with_raid_disks(
    _pexpect: ModuleType,
    qemu_executable: str,
    boot_image_build: BootImageBuild,
    raid_scsi_disks: List[ScsiDisk],
    ssh_executable: str,
    request: pytest.FixtureRequest,
) -> Iterator["BootImageVM"]:
    """A VM whose only disks are ``raid_scsi_disks`` (no virtio disk: those look rotational)."""

    yield from _launch_boot_image_vm(
        _pexpect=_pexpect,
        machine=x86_machine(qemu_executable, boot_image_build.iso_path, None, VM_LOGIN_TIMEOUT),
        boot_image_build=boot_image_build,
        vm_disk_image=None,
        extra_disks=[],
        ssh_executable=ssh_executable,
        request=request,
        scsi_disks=raid_scsi_disks,
    )


@pytest.fixture(scope="module")
def hba_scsi_disks(tmp_path_factory: pytest.TempPathFactory) -> Iterator[List[ScsiDisk]]:
    """An SSD on virtio-scsi plus an HDD behind an LSI SAS1068 HBA (``mptsas``),
    the user's first BIOS PC in small (task queue item 48, #344)."""

    disks = [
        ScsiDisk(
            path=_create_disk_image(tmp_path_factory, prefix="boot-image-hba-ssd", size_bytes=4 * 1024**3),
            rotational=False,
            serial="ssd",
        ),
        ScsiDisk(
            path=_create_disk_image(tmp_path_factory, prefix="boot-image-hba-hdd", size_bytes=5 * 1024**3),
            rotational=True,
            serial="hbahdd",
            bus=Bus.MPTSAS,
        ),
    ]
    try:
        yield disks
    finally:
        _remove_disk_images([disk.path for disk in disks])


@pytest.fixture(scope="module")
def boot_image_vm_with_hba_disk(
    _pexpect: ModuleType,
    qemu_executable: str,
    boot_image_build: BootImageBuild,
    hba_scsi_disks: List[ScsiDisk],
    ssh_executable: str,
    request: pytest.FixtureRequest,
) -> Iterator["BootImageVM"]:
    """A VM with ``hba_scsi_disks`` only."""

    yield from _launch_boot_image_vm(
        _pexpect=_pexpect,
        machine=x86_machine(qemu_executable, boot_image_build.iso_path, None, VM_LOGIN_TIMEOUT),
        boot_image_build=boot_image_build,
        vm_disk_image=None,
        extra_disks=[],
        ssh_executable=ssh_executable,
        request=request,
        scsi_disks=hba_scsi_disks,
    )


@pytest.fixture(scope="module")
def ambiguous_ssd_scsi_disks(tmp_path_factory: pytest.TempPathFactory) -> Iterator[List[ScsiDisk]]:
    """The user's first BIOS PC in small (task queue item 34), on SATA: an SSD
    named as the user's (``G.SKILL 128GB SSD``) that reports no rotation rate,
    so the guest calls it rotating, plus an equal pair of HDDs.  On SATA the
    kernel truncates ``device/model`` to 16 characters, dropping the "D"
    (#336); the earlier SCSI stand-in ("TEST SSD") did not model that."""

    sizes = (
        ("ssd", None, 4, "G.SKILL 128GB SSD"),
        ("hdda", True, 5, "ST3750528AS"),
        ("hddb", True, 5, "ST3750528AS"),
    )
    disks: List[ScsiDisk] = []
    for serial, rotational, gib, model in sizes:
        path = _create_disk_image(
            tmp_path_factory, prefix=f"boot-image-class-{serial}", size_bytes=gib * 1024**3
        )
        disks.append(
            ScsiDisk(path=path, rotational=rotational, serial=serial, model=model, bus=Bus.SATA)
        )
    try:
        yield disks
    finally:
        _remove_disk_images([disk.path for disk in disks])


@pytest.fixture(scope="module")
def boot_image_vm_with_ambiguous_ssd(
    _pexpect: ModuleType,
    qemu_executable: str,
    boot_image_build: BootImageBuild,
    ambiguous_ssd_scsi_disks: List[ScsiDisk],
    ssh_executable: str,
    request: pytest.FixtureRequest,
) -> Iterator["BootImageVM"]:
    """A VM whose only disks are ``ambiguous_ssd_scsi_disks``."""

    yield from _launch_boot_image_vm(
        _pexpect=_pexpect,
        machine=x86_machine(qemu_executable, boot_image_build.iso_path, None, VM_LOGIN_TIMEOUT),
        boot_image_build=boot_image_build,
        vm_disk_image=None,
        extra_disks=[],
        ssh_executable=ssh_executable,
        request=request,
        scsi_disks=ambiguous_ssd_scsi_disks,
    )


__all__ = [
    "BootImageBuild",
    "BuiltArtifact",
    "build_boot_artifact",
    "RunTimings",
    "DEFAULT_LOGIN_TIMEOUT",
    "DEFAULT_LEDGER_PATH",
    "DEFAULT_SPAWN_TIMEOUT",
    "REPO_ROOT",
    "SSHKeyPair",
    "VM_LOGIN_TIMEOUT",
    "VM_SPAWN_TIMEOUT",
    "_pexpect",
    "_read_timeout_env",
    "_resolve_ledger_path",
    "_require_executable",
    "_launch_boot_image_vm",
    "allocate_ssh_forward_port",
    "qemu_base_command",
    "qemu_common_args",
    "boot_image_build",
    "boot_image_iso",
    "boot_ssh_key_pair",
    "boot_image_vm",
    "boot_image_vm_for_hotplug",
    "boot_image_vm_from_usb_stick",
    "boot_image_vm_with_raid_disks",
    "boot_image_vm_with_hba_disk",
    "hba_scsi_disks",
    "raid_scsi_disks",
    "ambiguous_ssd_scsi_disks",
    "boot_image_vm_with_ambiguous_ssd",
    "nix_executable",
    "probe_qemu_version",
    "qemu_executable",
    "ssh_executable",
    "ssh_keygen_executable",
    "usb_boot_stick",
    "vm_disk_image_factory",
]
