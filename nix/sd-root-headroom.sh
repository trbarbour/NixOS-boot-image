#!/usr/bin/env bash
# Give the SD image's root filesystem headroom for the first boot
# (trbarbour/NixOS-boot-image#364; task queue item 59; run as
# sdImage.preBuildCommands, see flake.nix).
#
# nixpkgs' make-ext4-fs.nix shrinks the filesystem to its minimum
# (resize2fs -M) and adds 16 MiB.  Shrinking drops whole block groups with
# their inodes, so the free inodes left are a lottery (49 in the 0.33.1
# image).  Stage-1 activation and Switch Root write to this filesystem
# before stage 2's expand-root-partition grows it, and failed with
# "No space left on device".  Growing the filesystem adds block groups, each
# with its inodes; the postcondition then fails the build, not the boot.
#
# Usage: sd-root-headroom.sh ROOT_FS_IMAGE
# Grows ROOT_FS_IMAGE in place (making it writable if it is ours) and prints
# its path; refuses a read-only file that is not ours (a store path).
# Needs e2fsprogs on PATH.
# Tunable for tests: SD_ROOT_HEADROOM_MIB (default 256),
# SD_ROOT_MIN_FREE_INODES (default 8192), SD_ROOT_MIN_FREE_MIB (default 128).
set -euo pipefail

root_fs=${1:?usage: sd-root-headroom.sh ROOT_FS_IMAGE}
headroom_mib=${SD_ROOT_HEADROOM_MIB:-256}
min_free_inodes=${SD_ROOT_MIN_FREE_INODES:-8192}
min_free_mib=${SD_ROOT_MIN_FREE_MIB:-128}

field() { # field NAME IMAGE: one numeric field of the superblock
  dumpe2fs -h "$2" 2>/dev/null | awk -F: -v name="$1" '$1 == name { gsub(/ /, "", $2); print $2 }'
}

if [ ! -w "$root_fs" ]; then
  if [ -O "$root_fs" ]; then
    # Ours but read-only: sd-image.nix's decompressed ./root-fs.img, which
    # zstd gives the store file's mode (0444).  Grow it in place.
    chmod u+w "$root_fs"
  else
    # Not ours: a store path, as an uncompressed build (sdImage.compressImage
    # off) would pass.  The flake keeps compression on (flake check
    # sd-root-headroom), so refuse rather than keep an untested copy branch.
    echo "sd-root-headroom: $root_fs is not writable and not ours; expected sd-image.nix's decompressed root-fs.img (sdImage.compressImage)" >&2
    exit 1
  fi
fi

block_size=$(field "Block size" "$root_fs")
block_count=$(field "Block count" "$root_fs")
new_count=$(( block_count + headroom_mib * 1024 * 1024 / block_size ))
truncate -s $(( new_count * block_size )) "$root_fs"
resize2fs "$root_fs" "$new_count" >&2
e2fsck -n -f "$root_fs" >&2

free_inodes=$(field "Free inodes" "$root_fs")
free_mib=$(( $(field "Free blocks" "$root_fs") * block_size / 1024 / 1024 ))
echo "sd-root-headroom: +${headroom_mib} MiB: ${free_inodes} free inodes, ${free_mib} MiB free" >&2
if [ "$free_inodes" -lt "$min_free_inodes" ]; then
  echo "sd-root-headroom: only ${free_inodes} free inodes (need ${min_free_inodes}); raise SD_ROOT_HEADROOM_MIB" >&2
  exit 1
fi
if [ "$free_mib" -lt "$min_free_mib" ]; then
  echo "sd-root-headroom: only ${free_mib} MiB free (need ${min_free_mib}); raise SD_ROOT_HEADROOM_MIB" >&2
  exit 1
fi
echo "$root_fs"
