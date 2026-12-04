# 📜 Changelog — Automated Pre-NixOS Setup Design

### v0.1 — 2025-08-31
- Initial draft created from requirements (`automated-pre-nixos-setup.md`) via design-debate template.  
- Included baseline goals: deterministic RAID/LVM setup, ext4 everywhere, serial console output, NIC rename to `lan`.  
- Style: fully detailed, explanatory sections.

### v0.2 — 2025-09-01
- Added **equal-size RAID set requirement**: no truncation of larger disks, no mismatched arrays.  
- Clarified RAID heuristics (SSD pair RAID0 by default, HDD RAID1/5/6 depending on count).  
- Expanded pseudocode for inventory and RAID grouping.

### v0.3 — 2025-09-03
- Refined **swap policy**:  
  - Default: **VG `swap`** on HDD RAID1 mirror.  
  - Fallback: if no `swap` VG possible, create swap LV on **VG `large`** (HDD only).  
  - Never use SSD/NVMe for swap.  
- Adjusted LVM layout to include `swap/swap` LV, with fallback to `large/swap`.

### v0.4 — 2025-09-05
- Added **serial-console resilience**:  
  - All serial writes best-effort and non-blocking, wrapped in timeouts.  
  - Absence or disconnection of serial console must not cause hangs/failures.  
  - Logs always duplicated to journald and `/var/log`.  
- Expanded **State Machine / Flow** to detail non-blocking log fan-out and serial handling.  
- Enhanced **Risks & Mitigations** with explicit coverage of serial device failures.  
- Expanded **Test Plan** with T9 (no serial console scenario).  
- Corrected and fully expanded document back into original detailed style (no “unchanged” placeholders).  
- Header updated to **Draft v0.4**, dated 2025-09-05.

### v0.5 — 2025-09-08
- Added Python project skeleton with inventory, planner, apply, network modules and CLI.
- Implemented disk enumeration, grouping heuristics, basic plan generation, and stub application.
- Introduced pytest test suite covering inventory, planning, apply, network, and CLI behaviour.

### v0.6 — 2025-09-09
- Added Nix flake packaging with dev shell and packaged runtime dependencies.

### v0.7 — 2025-09-09
- Added NixOS module and flake export for optional service.

### v0.8 — 2025-09-09
- Defined ISO configuration in flake and documented build instructions.

### v0.9 — 2025-09-09
- Clarified volume group naming: only the largest SSD/HDD bucket uses `main` or `large`; smaller buckets get suffixed names and remain unmounted.

### v0.10 — 2025-09-09
- Replaced assumption of external `authorized_keys` with built-in root SSH key.
- Documented key-only login and requirement to replace the embedded key when building images.

### v0.11 — 2025-09-10
- Clarified serial-console login: bootloader and kernel configured for serial, serial `getty` started.
- Root password remains usable for console logins while SSH password auth is disabled.
- Logging fan-out writes to the kernel console instead of a hardcoded serial device.

### v0.12 — 2025-09-11
- Deferred OpenSSH startup until after `secure_ssh` hardens configuration, preventing password-logins during boot.
- Documented manual disk provisioning workflow via interactive `pre-nixos-tui`.

### v0.13 — 2025-09-11
- Extended the TUI to display the machine's current IP address.

### v0.14 — 2025-09-11
- TUI now reports when the embedded SSH key is missing or no IP address is
  assigned.

### v0.15 — 2025-09-11
- Documented a pictorial TUI layout with four-column disk→array→VG→LV flow.
- Added design for zoomable overview/detailed modes driven by terminal size.
- Captured requirement to toggle between existing storage state and planned
  layout, highlighting differences directly in the UI.

### v0.16 — 2025-09-11
- Refined the TUI density handling to probe the layout off-screen and choose the
  richest profile that fits the current terminal instead of relying on a static
  80×24 cutoff.
- Clarified that manual zoom is anchored on the focused branch so comparisons
  keep the same subtree centred when switching views.

### v0.17 — 2025-09-11
- Published detailed ASCII mock frames under `docs/tui-mockups/` covering mixed
  SSD/HDD plans, the auto-scaled 80×24 minimal profile, and side-by-side
  existing-versus-planned comparisons.
- Linked the main design doc to those mocks so implementers have copy-ready
  targets for rendering behaviour.

### v0.18 — 2025-09-11
- Synced main design doc to Draft v0.18 with storage erasure notes matching the
  recent cleanup flow changes.

### v0.19 — 2025-09-12
- Documented the limitation of pre-apply storage erasure (only existing
  descendants are visible pre-partition) and the new cheap follow-up scrub that
  zeros planned md member metadata and retries Disko once after a failure.

### v0.20 — 2025-12-12
- Updated the main design to the global graph-based cleanup (lsblk + LVM +
  losetup), leaf-to-root teardown with explicit LV/VG deactivation, resilient
  metadata wiping even after partial teardown, and richer diagnostics for wipe
  and partition-refresh failures.

### v0.21 — 2025-12-13
- Clarified that storage cleanup now deletes LVM metadata (lvremove/vgremove/
  pvremove) before zeroing md superblocks and wiping residual signatures.

### v0.22 — 2026-10-19
- Added §7.6.1, the AArch64 (Pi 4 / CM4) installed bootloader:
  - the Pi firmware with an NVMe-capable U-Boot and extlinux on the shared FAT `/boot`;
  - the platform is declared by the image.
- This follows finding E9a: stock U-Boot has no NVMe driver.

### v0.23 — 2026-10-20
- §7.6.1: added the Raspberry Pi `BOOT_ORDER` check (R-B2). Installation is refused unless NVMe boots before SD; the EEPROM is read only.

### v0.24 — 2026-10-21
- Added §7.8.1, site settings: the root key and auto-install are supplied purely, from a directory outside git, as the flake input `site` or through `lib.mkBootImage`. This covers the ISO and the SD image.

### v0.25 — 2026-10-22
- §7.6.1: the Pi's loader settings moved from the managed block to a separate, imported module with `mkForce`. In the managed block they duplicated `nixos-generate-config`'s lines, which is a parse error (#320, found by CM4 acceptance).

### v0.26 — 2026-10-23
- Added the primary console (R-C2): the site setting `primaryConsole`, serial by default on AArch64 and display on x86. Serial primary appends the serial console once more. R-P2 is amended so that the order of the SD image's consoles may change, but not their set.
- §7.6.1: the Pi boot module also puts `pcie-brcmstb` and `nvme` in the installed initrd (#323).

### v0.27 — 2026-10-30
- §5, §7.3, §7.6.1: the ESP is sized at 3% of its disk, clamped to [1 GiB, 4 GiB], instead of a fixed 1 GiB (R-B3). Array members share one size, from the smallest member. The boot image's SD layout is unchanged (R-P2); its FAT partition holds no generations.
- §7.3: the ESP labels are `EFI`, `EFI2`, …, as the planner has always made them (the text said `ESP`).

### v0.28 — 2026-10-31
- §7.6.0: x86 installs under legacy BIOS (R-B1 amended, R-B4).
  - The firmware mode is detected at install time.
  - The x86 boot disks get a BIOS boot partition (EF02, partition 1).
  - Under BIOS, `/boot` and GRUB go on the first non-NVMe disk set (main, other SSDs, swap, large).
  - GRUB targets the boot disks by `by-id`.
  - With no bootable disk, the install is refused before provisioning.
- §7.3: the per-disk layout notes the EF02 partition.

### v0.29 — 2026-10-31
- R-C2: console variant packages (`bootImageSerial`, `bootImageSdDisplay`). Image names carry `-serial`/`-display` when the primary console differs from the format's default.

### v0.30 — 2026-11-06
- §7.7: a manual run reuses the boot's LAN configuration instead of renaming the NIC and waiting for DHCP again (task queue item 35).

### v0.31 — 2026-11-07
- §7.1: disk classes (R-S3, R-S4). A disk named SSD but reported as rotating is unconfirmed until the user answers (TUI or `--ssd`/`--hdd`); unattended runs neither provision nor install meanwhile. The TUI can set any disk's class (task queue item 34).

### v0.32 — 2026-11-08
- §7.1: a disk's model comes from the ATA IDENTIFY data (`device/vpd_pg89`) when present: on SATA, `device/model` is 16 characters, so `G.SKILL 128GB SSD` lost its "D" and R-S3 never asked (#336).


### v0.33 — 2026-11-09
- §7.7.1: an automatic install waits for an IPv4 address and a default route on `lan` (R-I1, task queue item 44); an explicit request runs with a warning.

### v0.34 — 2026-11-10
- §7.8.1: the optional site setting `rootHashedPassword` gives the installed system's root a console password (R-A1, R-A2; task queue item 45).

### v0.35 — 2026-11-11
- §7.2.1: the boot image never starts a degraded md array on its own (R-S5, #344). mdadm's last-resort units are masked in its initrd and system.

### v0.36 — 2026-11-11
- §7.1: the x86 image's initrd carries common SAS/RAID controller drivers (R-S6, task queue item 48).

### v0.37 — 2026-11-11
- §7.2.2: the installed system reports degraded or inactive md arrays at login and through mdadm's PROGRAM hook, instead of `MAILADDR root` (R-S7, task queue item 49).

### v0.38 — 2026-11-11
- §7.7.2: the installer adopts the static network settings when it has no address, and the static settings gain DNS servers (R-N1–R-N3, task queue item 41).
- §7.7.2 (same draft, after review): the installed system's DNS goes in `networking.nameservers`, since the declared `lan` unit is shadowed by NixOS's `40-lan.network`; `PRE_NIXOS_EXEC` and `--dry-run` guard the installer's reconfiguration.

### v0.39 — 2026-11-11
- §7.1: at boot, pre-nixos waits for the set of disks to settle before detection and the plan; a plan records its disks, and nothing is written if they changed before the first write (R-D1–R-D4, task queue item 50).

### v0.40 — 2026-11-11
- §7.7.0 (new): the installed system's `lan` has one network unit, from NixOS's `networking.interfaces.lan`; the shadowed `systemd.network.networks."lan"` is gone (R-N4, task queue item 52).

### v0.41 — 2026-11-12
- §7.1: the inventory reads each disk's serial where its bus puts it (virtio `serial`, NVMe `device/serial`, SCSI/SAS/SATA `device/vpd_pg80`); before, only NVMe disks had one (task queue item 53).

### v0.42 — 2026-11-12
- §7.4: no sliver LVs. An optional LV that would get less than 1 GiB, or less than its request if smaller, is omitted (R-L1, task queue item 11).

### v0.43 — 2026-11-23
- §7.8.1: the site is the only source of build-time settings; the legacy `PRE_NIXOS_ROOT_KEY` / `PRE_NIXOS_AUTO_INSTALL` fallback (design D2c) is removed, and its variables, if set under `--impure`, are an evaluation error (R-A3, task queue item 57).

### v0.44 — 2026-12-02
- §7.8.2 (new): the SD image's root filesystem is grown by 256 MiB at build time, and the build fails without 8192 free inodes and 128 MiB; nixpkgs' shrink-to-minimum had left 49 free inodes and the first boot failed at Switch Root (R-P3, #364, task queue item 59).

### v0.45 — 2026-12-02
- §7.8.3 (new): the installers' initrd emergency shell is reachable on the console without a password; the SD installer's was locked (R-A4, task queue item 60, #364).

### v0.46 — 2026-12-04
- §7.6.1: the installed Pi keeps the firmware's device tree on purpose (`useGenerationDeviceTree = false`, no `FDTDIR`); before, only a failing fdtdir lookup kept it (task queue item 61).
