"""The SD installer's initrd emergency shell is reachable (task queue item 60,
reqs §2.7 R-A4).

On the CM4 (trbarbour/NixOS-boot-image#364) a stage-1 failure ended in
"Cannot open access to console, the root account is locked", so its cause
could not be read on the board.  This boots the SD image's own system closure
(as ``test_aarch64_boot.py`` does) straight into the initrd's emergency target
and requires a working root shell on the serial console, without a password.

Test-only kernel parameters, after the image's own (R-P2 keeps those intact):
- ``console=ttyAMA0,115200n8``: sulogin talks to ``/dev/console``, the last
  ``console=``.  The image's is ``ttyS0``, the Pi's mini UART (R-C2); QEMU
  ``virt`` has only the PL011, ``ttyAMA0``.  Without this the emergency shell
  started (4.6 s) but its prompt went to no serial port the test reads
  (2026-12-02 run).  On the CM4, ``ttyS0`` is the serial line itself.
- ``rd.systemd.unit=emergency.target``: boot straight to the emergency shell.
"""

from __future__ import annotations

from pathlib import Path
from types import ModuleType

import pytest

from tests.vm.aarch64_fixtures import Aarch64Build
from tests.vm.fixtures import _require_executable, qemu_base_command
from tests.vm.machines import AARCH64_LOGIN_TIMEOUT, aarch64_machine

pytestmark = [pytest.mark.vm, pytest.mark.slow, pytest.mark.aarch64]

LOCKED = "root account is locked"
# util-linux sulogin, run by systemd's emergency.service.
PROMPT = r"(?i)press enter for maintenance|give root password|maintenance"
# Proves a shell evaluates the command: its echo shows "$((6*7))", not 42.
COMMAND = "echo EMERGENCY-$((6*7))"
ANSWER = "EMERGENCY-42"


def test_the_initrd_emergency_shell_is_reachable(
    _pexpect: ModuleType,
    aarch64_boot_image_build: Aarch64Build,
    aarch64_sd_card: Path,
    tmp_path: Path,
) -> None:
    machine = aarch64_machine(
        _require_executable("qemu-system-aarch64"),
        aarch64_boot_image_build.system,
        aarch64_sd_card,
        extra_kernel_params=("console=ttyAMA0,115200n8", "rd.systemd.unit=emergency.target"),
    )
    log_path = tmp_path / "serial.log"
    command = qemu_base_command(machine)
    with log_path.open("w", encoding="utf-8") as log:
        child = _pexpect.spawn(
            command[0], command[1:], encoding="utf-8", codec_errors="ignore",
            timeout=AARCH64_LOGIN_TIMEOUT,
        )
        child.logfile_read = log
        try:
            index = child.expect([LOCKED, PROMPT])
            assert index == 1, "the initrd emergency shell is locked (#364)"
            child.sendline("")  # sulogin: Enter, with root's empty password
            child.sendline(COMMAND)
            child.expect(ANSWER, timeout=300)
        except (_pexpect.TIMEOUT, _pexpect.EOF, AssertionError) as exc:
            log.flush()
            tail = "\n".join(log_path.read_text(encoding="utf-8", errors="replace").splitlines()[-60:])
            raise AssertionError(f"{exc}\n--- serial log tail ---\n{tail}") from exc
        finally:
            child.terminate(force=True)
