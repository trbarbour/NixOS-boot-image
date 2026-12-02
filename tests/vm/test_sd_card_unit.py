"""The AArch64 VM tests' virtual SD card is writable for any user (task queue
item 18).

Tier 3's first CI run (2026-12-02, run 46885026419) failed every AArch64
test in setup: ``truncate -s 8589934592 sd.img`` exited 1.  ``zstd -d`` gives
its output the source's mode, and the source is a read-only store file
(0444), so the decompressed card was 0444 too: fine as root (local runs),
"Permission denied" for the runner user.  Verified in isolation: 444 out of
a 444 source, and a non-root ``truncate`` refused.
"""

from __future__ import annotations

import stat
import subprocess
from pathlib import Path

from tests.vm.aarch64_fixtures import make_sd_card


def test_a_card_from_a_read_only_image_is_writable_and_card_sized(tmp_path: Path) -> None:
    raw = tmp_path / "image.img"
    raw.write_bytes(b"\x01" * 4096)
    image = tmp_path / "image.img.zst"
    subprocess.run(["zstd", "-q", str(raw), "-o", str(image)], check=True)
    image.chmod(0o444)  # as in the Nix store

    card = make_sd_card(image, tmp_path / "card" / "sd.img", size=1024 * 1024)

    mode = card.stat().st_mode
    assert mode & stat.S_IWUSR, oct(mode)
    assert card.stat().st_size == 1024 * 1024
    assert card.read_bytes()[:4096] == raw.read_bytes()


def test_an_image_larger_than_the_card_is_refused(tmp_path: Path) -> None:
    raw = tmp_path / "image.img"
    raw.write_bytes(b"\x01" * 8192)
    image = tmp_path / "image.img.zst"
    subprocess.run(["zstd", "-q", str(raw), "-o", str(image)], check=True)
    try:
        make_sd_card(image, tmp_path / "sd.img", size=4096)
    except AssertionError as exc:
        assert "no longer fits" in str(exc)
    else:
        raise AssertionError("an image larger than the card was accepted")
