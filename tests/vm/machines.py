"""The emulated machine a VM test boots: emulator, platform arguments, timeouts.

x86_64 boots the ISO (CD-ROM or USB stick, ``tests/vm/boot_medium.py``).
AArch64 (AArch64 plan §4, item 7) boots the SD image's own system closure with
a direct kernel boot on ``qemu-system-aarch64 -M virt``: the Pi firmware chain
is not emulated (user decision U5).  Every test-only kernel parameter is
justified in notes/2026-10-19T031843Z-aarch64-e5-spike.md.
"""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Optional, Sequence, Tuple

from tests.vm.boot_medium import UsbStick, boot_medium_args

# E5 run3: under TCG, udev coldplug outlasts systemd's 90 s default device
# timeout, so serial-getty@ttyAMA0 failed ("Timed out waiting for device").
AARCH64_TEST_KERNEL_PARAMS = ("systemd.default_device_timeout_sec=900",)
# E5 runs 4-7: boot to root login took 234-280 s under TCG.
AARCH64_LOGIN_TIMEOUT = 900


# QEMU's accelerators, in order of preference (task queue item 18, D3): KVM
# where the host has it, TCG otherwise.
KVM_THEN_TCG = ("kvm", "tcg")
# A named guest CPU model (-cpu cortex-a72) does not run under KVM on ARM,
# and a failed vCPU initialisation does not fall back (Codex on #367).
TCG_ONLY = ("tcg",)


@dataclass(frozen=True)
class Machine:
    executable: str
    platform_args: Tuple[str, ...]
    login_timeout: int
    accelerators: Tuple[str, ...] = KVM_THEN_TCG

    def __post_init__(self) -> None:
        assert self.login_timeout > 0, self.login_timeout
        assert self.accelerators and set(self.accelerators) <= {"kvm", "tcg"}, self.accelerators


@dataclass(frozen=True)
class Aarch64System:
    """Boot files of a NixOS system closure (``config.system.build.toplevel``)."""

    toplevel: Path

    @property
    def kernel_params(self) -> str:
        return (self.toplevel / "kernel-params").read_text(encoding="utf-8").strip()

    def kernel_command_line(self, extra: Sequence[str] = ()) -> str:
        """The image's parameters, its init, the test-only ones, then ``extra``
        (last, so that e.g. ``rd.systemd.unit=`` wins; item 60)."""

        return " ".join(
            [self.kernel_params, f"init={self.toplevel}/init", *AARCH64_TEST_KERNEL_PARAMS, *extra]
        )


def x86_machine(
    executable: str, iso_path: Path, usb_stick: Optional[UsbStick], login_timeout: int
) -> Machine:
    return Machine(
        executable=executable,
        platform_args=tuple(boot_medium_args(iso_path, usb_stick)),
        login_timeout=login_timeout,
    )


def aarch64_machine(
    executable: str,
    system: Aarch64System,
    sd_card: Path,
    *,
    extra_kernel_params: Sequence[str] = (),
) -> Machine:
    """``virt`` with the SD card as the first virtio disk (``/dev/vda``)."""

    return Machine(
        executable=executable,
        platform_args=(
            "-M", "virt",
            "-cpu", "cortex-a72",
            "-kernel", str(system.toplevel / "kernel"),
            "-initrd", str(system.toplevel / "initrd"),
            "-append", system.kernel_command_line(extra_kernel_params),
            "-drive", f"file={sd_card},if=virtio,format=raw",
        ),
        login_timeout=AARCH64_LOGIN_TIMEOUT,
        accelerators=TCG_ONLY,
    )


__all__ = [
    "KVM_THEN_TCG",
    "TCG_ONLY",
    "AARCH64_LOGIN_TIMEOUT",
    "AARCH64_TEST_KERNEL_PARAMS",
    "Aarch64System",
    "Machine",
    "aarch64_machine",
    "x86_machine",
]
