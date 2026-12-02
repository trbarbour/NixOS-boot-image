"""The SD image's root filesystem keeps headroom for the first boot
(trbarbour/NixOS-boot-image#364, task queue item 59).

nixpkgs' ``make-ext4-fs.nix`` builds the root filesystem with ``mkfs.ext4 -d``,
shrinks it with ``resize2fs -M`` and adds 16 MiB.  Shrinking drops whole block
groups with their inodes, so the free inodes left are whatever the last kept
group has spare: the 0.33.1 image had 49 of 258048.  Stage-1 activation and
Switch Root run on that filesystem before stage 2's ``expand-root-partition``
grows it, and failed with "No space left on device".

``nix/sd-root-headroom.sh`` runs as ``sdImage.preBuildCommands``: it grows the
image by a fixed headroom and fails the build unless enough inodes and blocks
are free afterwards.  These tests use real e2fsprogs on a small image built the
way ``make-ext4-fs.nix`` builds it.
"""

from __future__ import annotations

import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path
from typing import Dict

import pytest

REPO = Path(__file__).resolve().parents[1]
SCRIPT = REPO / "nix" / "sd-root-headroom.sh"
MIB = 1024 * 1024


def _tool(name: str) -> str:
    for directory in (*os.environ.get("PATH", "").split(os.pathsep), "/sbin", "/usr/sbin"):
        candidate = Path(directory) / name
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return str(candidate)
    raise AssertionError(f"{name} (e2fsprogs) is required for this test")


def _env() -> Dict[str, str]:
    tools = os.pathsep.join(sorted({str(Path(_tool(n)).parent) for n in ("mkfs.ext4", "resize2fs", "dumpe2fs", "e2fsck")}))
    return {**os.environ, "PATH": tools + os.pathsep + os.environ.get("PATH", "")}


def _header(image: Path) -> Dict[str, int]:
    out = subprocess.run([_tool("dumpe2fs"), "-h", str(image)], capture_output=True, text=True, check=True).stdout
    fields = dict(re.findall(r"^([A-Za-z ]+):\s+(\d+)$", out, flags=re.MULTILINE))
    return {k: int(v) for k, v in fields.items()}


def _make_ext4_fs_image(tmp_path: Path, files: int = 3060) -> Path:
    """As nixpkgs' make-ext4-fs.nix: mkfs -d, shrink to the minimum, +16 MiB.

    The geometry is scaled down but keeps the real image's proportions: block
    groups (32 MiB, 512 inodes) larger than make-ext4-fs's 16 MiB slack, and
    files spanning several groups (the real image: 32 groups of 128 MiB and
    8064 inodes).  3060 files plus ext4's 11 reserved inodes fill six groups
    but one inode, as the 0.33.1 image's left 49 free."""

    root = tmp_path / "rootImage"
    root.mkdir()
    for i in range(files):
        (root / f"f{i}").write_text("x")
    image = tmp_path / "root.ext4"
    with image.open("wb") as handle:
        handle.truncate(256 * MIB)
    env = _env()
    subprocess.run([_tool("mkfs.ext4"), "-q", "-b", "4096", "-g", "8192", "-i", "65536", "-d", str(root), str(image)], check=True, env=env)
    subprocess.run([_tool("resize2fs"), "-M", str(image)], check=True, capture_output=True, env=env)
    h = _header(image)
    new = h["Block count"] + 16 * MIB // h["Block size"]
    subprocess.run([_tool("resize2fs"), str(image), str(new)], check=True, capture_output=True, env=env)
    return image


def _run(image: Path, cwd: Path, *, unprivileged: bool = False, **env: str) -> subprocess.CompletedProcess[str]:
    """Run the script; ``unprivileged`` drops root (as the Nix builder is not
    root), so that a read-only file really is not writable to it."""

    command = ["bash", str(SCRIPT), str(image)]
    if unprivileged and os.geteuid() == 0:
        command = [_tool("setpriv"), "--reuid=65534", "--regid=65534", "--clear-groups", *command]
    return subprocess.run(command, cwd=cwd, capture_output=True, text=True, env={**_env(), **env})


def test_make_ext4_fs_leaves_almost_no_free_inodes(tmp_path: Path) -> None:
    """The hazard itself: after the shrink, free inodes are only what the last
    group has spare, far below what a first boot creates."""

    h = _header(_make_ext4_fs_image(tmp_path))
    assert h["Inode count"] > h["Inodes per group"], h  # several groups
    assert h["Free inodes"] < h["Inodes per group"] // 8, h


def test_the_headroom_is_added_and_checked(tmp_path: Path) -> None:
    image = _make_ext4_fs_image(tmp_path)
    before = _header(image)
    result = _run(image, tmp_path, SD_ROOT_HEADROOM_MIB="64", SD_ROOT_MIN_FREE_INODES="1024", SD_ROOT_MIN_FREE_MIB="32")
    assert result.returncode == 0, result.stderr
    out = Path(result.stdout.strip())
    after = _header(out)
    assert after["Free inodes"] >= 1024 > before["Free inodes"], (before, after)
    assert after["Inode count"] > before["Inode count"], (before, after)  # groups added
    assert after["Free blocks"] * after["Block size"] >= 32 * MIB
    assert out.stat().st_size == after["Block count"] * after["Block size"]
    subprocess.run([_tool("e2fsck"), "-n", "-f", str(out)], check=True, capture_output=True)


def test_a_read_only_image_is_copied_not_modified() -> None:
    """As sdImage.preBuildCommands documents: root_fs may be a store path.

    Under a fresh directory in /tmp: pytest's own temporary root is private
    to its user, and the unprivileged run must be able to read the image."""

    base = Path(tempfile.mkdtemp(prefix="sd-root-headroom-"))
    try:
        base.chmod(0o755)
        image = _make_ext4_fs_image(base)
        original = image.read_bytes()
        image.chmod(0o444)
        work = base / "work"
        work.mkdir()
        work.chmod(0o777)  # the unprivileged run writes its copy here
        result = _run(image, work, unprivileged=True, SD_ROOT_HEADROOM_MIB="64",
                      SD_ROOT_MIN_FREE_INODES="1024", SD_ROOT_MIN_FREE_MIB="32")
        assert result.returncode == 0, result.stderr
        assert Path(result.stdout.strip()).resolve().parent == work.resolve()
        assert image.read_bytes() == original
    finally:
        shutil.rmtree(base)


def test_a_read_only_decompressed_image_of_our_own_is_grown_in_place() -> None:
    """The real build (0.33.2's first VM run): sd-image.nix decompresses the
    root filesystem to ./root-fs.img, and zstd gives it the store file's mode,
    0444.  The script copied it onto itself ("cp: './root-fs.img' and
    './root-fs.img' are the same file").  A file the builder owns is made
    writable and grown in place: no 4 GiB copy."""

    base = Path(tempfile.mkdtemp(prefix="sd-root-headroom-"))
    try:
        base.chmod(0o755)
        work = base / "work"
        work.mkdir()
        image = _make_ext4_fs_image(base)
        target = work / "root-fs.img"
        image.rename(target)
        if os.geteuid() == 0:
            for path in (work, target):
                os.chown(path, 65534, 65534)  # owned by the unprivileged builder
        target.chmod(0o444)
        result = _run(Path("./root-fs.img"), work, unprivileged=True, SD_ROOT_HEADROOM_MIB="64",
                      SD_ROOT_MIN_FREE_INODES="1024", SD_ROOT_MIN_FREE_MIB="32")
        assert result.returncode == 0, result.stderr
        assert (work / result.stdout.strip()).resolve() == target.resolve()
        assert sorted(p.name for p in work.iterdir()) == ["root-fs.img"]  # no copy
        assert _header(target)["Free inodes"] >= 1024
    finally:
        shutil.rmtree(base)


def test_too_little_headroom_fails_the_build(tmp_path: Path) -> None:
    image = _make_ext4_fs_image(tmp_path)
    result = _run(image, tmp_path, SD_ROOT_HEADROOM_MIB="0", SD_ROOT_MIN_FREE_INODES="1000000", SD_ROOT_MIN_FREE_MIB="1")
    assert result.returncode != 0
    assert "free inodes" in result.stderr


def test_the_sd_image_runs_the_script() -> None:
    text = (REPO / "flake.nix").read_text()
    assert "sd-root-headroom.sh" in text
    assert shutil.which("bash") is not None
