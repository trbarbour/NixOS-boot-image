# Upstreaming the U-Boot NVMe read/write translation fix

_Prepared 2026-12-09. Task queue item 62. Local copy: `nix/patches/uboot-nvme-rw-dma-translation.patch` (#316, 2026-10-20)._

## The bug
- Commit 09b1c0f98c0b ("nvme: Fix missing address translation for PCIe inbound access", Torsten Duwe, 2026-07-06) translates DMA addresses through the controller (`dev->udev`) everywhere except the I/O buffer in `nvme_blk_rw()`. There it uses `udev`, the block device, which has no `dma-ranges`.
- On a CM4 (inbound offset 0x4_0000_0000), reads report success but land at the wrong address.
- **Still present** in v2026.10 and in `next` at e82ab63cb18f (2026-12-04). Checked here; the GitHub mirror's `master` is frozen at "Prepare v2026.07".
- **Not checked:** whether someone has already posted a fix. lore.kernel.org and patchwork are unreachable from the build container. Search before sending, e.g. lore.kernel.org/u-boot for `nvme_blk_rw` or `dev_phys_to_bus`.

## The patch
- `2026-12-09T135929Z-u-boot-nvme-rw-translation.patch`: `git format-patch` output on top of `next` (e82ab63cb18f). It has the commit message, a `Fixes:` tag and the one-line change, identical to our local patch's hunk.
- U-Boot's `scripts/checkpatch.pl` reports only "Missing Signed-off-by", deliberately left to you.
- **Tested:** the same change on v2026.10 boots the user's CM4s from NVMe since 2026-10-20 (attempts 3–4, the 0.34.0 install on B3).

## Sending it (from your own U-Boot clone)
1. `git am <file>.patch` on current `master` or `next` of the official tree (source.denx.de/u-boot/u-boot).
2. `git commit --amend --reset-author -s`: makes you the author and adds your `Signed-off-by` (DCO).
   - It was developed with an AI assistant. Check U-Boot's current policy on that; e.g. the Linux kernel asks for an `Assisted-by:` trailer. Add whatever trailer it asks for.
3. `./scripts/checkpatch.pl` on the result: expect no errors.
4. Send with `git send-email` to the list, `u-boot@lists.u-boot-project.org` (MAINTAINERS in `next`), with these in Cc:
   - from `scripts/get_maintainer.pl`: Neil Armstrong (NVMe maintainer; committed 09b1c0f98c), Bin Meng (NVMe), Tom Rini, Peter Robinson (reviewed and tested 09b1c0f98c);
   - Torsten Duwe, the author of 09b1c0f98c.
5. Once merged and in a nixpkgs U-Boot, drop `nix/patches/uboot-nvme-rw-dma-translation.patch`. Item 62 tracks this.
