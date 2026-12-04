# Automated Pre-NixOS Setup — Design (per Design-Debate Template)

**Doc status:** Draft v0.46
**Date:** 2026-10-30 (UTC)
**Author:** ChatGPT  
**Based on:** `generic-debate-design-prompt-template.md` → applied to `automated-pre-nixos-setup.md` requirements

---

## 1) Problem Statement (What we must achieve)
Provision bare-metal servers to a **known, repeatable disk + network baseline** *before* running `nixos-install`. The process must be **non-interactive until SSH is available** over a **serial-console-friendly boot image**, discover heterogeneous storage/NICs, and apply **deterministic RAID + LVM heuristics** with **UEFI + GPT** and **ext4** filesystems (with dense inode options where indicated). NIC with physical link should be identified and **renamed to `lan`**. Outcome: a mounted `/mnt` target with labeled filesystems and a generated NixOS config stub, ready for hand-off or automated install.

---

## 2) Goals (Success criteria)
- **G1. Non-interactive boot to SSH:** From power-on of removable media to an SSH server reachable on the cabled NIC (renamed `lan`), with IP announced on serial console.
- **G2. Deterministic disk layout:** Auto-discovery builds an explicit **plan** (printed + logged); an operator can apply it via a TUI that displays the current IP address or a diagnostic message to create GPT, ESP, mdadm arrays, LVM VGs (`main`, `swap`, `large`), ext4 FS, labels, mount under `/mnt`.
- **G3. Requirements-compliant storage heuristics:**
  - **Equal-size RAID sets only** (tight tolerance, e.g., ≤1%). Do **not** truncate larger disks to smallest; leave mismatched disks unused unless explicitly configured.
  - SSD pair ⇒ **RAID0** by default (or **RAID1** in “careful” mode).
  - Rotational pair ⇒ **RAID1** (used for swap mirror partitions by default).
  - Rotational 3–5 ⇒ **RAID5** (bulk data tier).
  - Rotational ≥6 ⇒ **RAID6** (bulk data tier).
  - Prefer **LVM over partitions** for all data (special partitions excepted).
- **G4. UEFI + GPT:** Bootable on modern firmware using systemd-boot (or GRUB-UEFI as fallback if required).
- **G5. Ext4 everywhere:** Tuned mount options and **dense inode profile** for paths prone to many small files (e.g., `/nix`).
- **G6. Swap policy (with fallback):**
    - Prefer a dedicated **VG `swap`** backed by **HDD RAID1** (carved from small mirror partitions on two equal-size disks).
    - If **no `swap` VG** is present/possible, create a swap LV on **VG `large`** (rotating-disk only — RAID5/6 or single-HDD PV).
    - If no rotating tier exists, provision swap on the SSD-backed **VG `main`** when there is sufficient free capacity so the SSD swap can serve as a safety net when zram is exhausted. If free space is insufficient, omit swap entirely.
- **G7. Repeatable & idempotent:** Running twice is safe; decisions are logged; same hardware ⇒ same results.
- **G8. Team-usable artifacts:** Machine-readable **plan JSON**, **audit log**, and generated **NixOS config stubs** for later automation.
- **G9. Serial-console resilience:** All serial writes must be **best-effort and non-blocking**. If no serial console is present or if the device blocks writes, scripts must **never hang or fail**. Logging always falls back to journald, `/var/log`, and `dmesg`.

---

## 3) Non-Goals
- Full OS provisioning beyond the pre-install baseline (the final `nixos-install` run may optionally be triggered—and now defaults to running a minimal install when a root key is embedded—but it remains out of scope for *design guarantees*).
- Advanced crypto (e.g., LUKS), ZFS/btrfs, or multi-boot support.
- NIC bonding/VLANs or complex network topologies.

---

## 4) Context & Constraints (Reality we must respect)
- **Hardware variety:** EPYC servers, variable SSD/HDD/NVMe counts and sizes; some hosts have only SSDs, others add HDD groups for swap or bulk storage.
- **Boot path:** Removable media → serial console preferred (e.g., `console=ttyS0,115200n8`), but serial may be **absent or disconnected**. Scripts must not block on serial I/O.
- **Networking:** One or more NICs; must **identify the cabled NIC** and rename it to `lan` deterministically.
- **Filesystems:** **ext4** required; use **GPT** partitioning; **UEFI** boot; mount **by label**.
- **Preference:** **LVM** over partitions (except ESP and, if needed, BIOS-GRUB padding).

---

## 5) Definitions
- **ESP:** EFI System Partition (FAT32), mounted on `/boot`. Sized at 3% of its disk, clamped to [1 GiB, 4 GiB] (§7.3, R-B3).
- **main / swap / large:** LVM **Volume Groups**. `main` on SSD tier; `swap` on HDD RAID1 (if present); `large` on HDD RAID5/6 or single-HDD PV (if present). When multiple SSD or HDD buckets exist, only the largest uses the base name (`main`/`large`); smaller buckets receive numeric suffixes (e.g., `main_1`) and are left unmounted.
- **swap (policy):** A dedicated **VG `swap`** on **HDD RAID1** when possible; **fallback** is a swap LV on **VG `large`** (HDD-backed). When no rotating storage is available, use **VG `main`** (SSD/NVMe) if it has enough capacity for the configured swap size; otherwise skip swap entirely.
- **Careful mode:** Safety-biased decisions (e.g., SSD pair as RAID1, `discard` off by default, conservative `mkfs` options).
- **Plan:** The computed, human-readable + JSON-serializable description of intended storage and network actions.

---

## 6) Inputs & Configuration Surfaces
1. **Kernel parameters** (from `/proc/cmdline`):
   - `pre.mode={fast|careful}` (default: `fast`).
   - `pre.autoinstall={0|1}` (default: `0`; if `1`, proceed to `nixos-install` after staging `/mnt`).
   - `pre.host=NAME` (optional, used for labels/hostname).
   - `pre.plan.only={0|1}` (compute/print plan; do not apply).
2. **USB config file** (YAML/TOML at `/pre/config.{yml,toml}` on the boot media):
   - Overrides for RAID level decisions, ESP size, LV sizes, dense-inode targets, swap policy, etc.
   - SSH public keys path(s) to authorize.
3. **Host fingerprint** (optional) to pin known devices (e.g., by disk serial or NIC MAC) for deterministic naming or explicit overrides.

---

## 7) Discovery & Heuristics (Core logic)
### 7.1 Disk inventory
- **Controllers [R-S6]:** the x86 image's initrd adds the SAS/RAID drivers listed in `modules/pre-nixos/initrd-storage-drivers.nix` (`mptsas`, `mpt3sas`, `megaraid_sas`, `aacraid`, `smartpqi`, `isci`, `mvsas`, `pm80xx`) to NixOS's all-hardware list, whose SCSI part is incomplete. On the user's PC an LSI SAS1068E disk otherwise appeared only at 67.8 s, once the real root's udev loaded `mptsas` (task queue item 48, #344). udev loads them only for matching hardware.
- **Settling [R-D1, R-D2]** (`disk_settle.py`, `pre-nixos-wait-disks`; plans/2026-11-11T194943Z-disk-settle-design.md, task queue item 50):
  - The boot service runs `pre-nixos-wait-disks` first, before storage detection, which reads the same disks. It polls the inventory every second until the set has been unchanged for the quiet period, restarting it at each change, for at most the bound. It shows "pre-nixos: waiting for the disks to settle" on the consoles.
  - A disk is identified by `(name, size, serial)`: not by its model, which a slow device can report late, nor its rotational flag.
  - Exit 0 settled; 2 still changing at the bound; 1 an error. On 2 or 1 the service runs `pre-nixos --plan-only` (`DETAIL=disks-unsettled` or `disk-wait-error`) and drops a forced cleanup, which would otherwise wipe on an incomplete view.
- **The plan's disks [R-D3, R-D4]:** `planner.plan_storage` records the disks it planned for as `plan["inventory"]`.
  - The CLI and the TUI call `inventory.verify_plan_disks` (the inventory again, without the protected disks, as when planning) before any question, and again right before each write: the cleanup of existing storage, explicit partitioning, and disko.
  - On a difference, the CLI records `REASON=disks-changed` and exits 4, which the boot service reports as `STATE=plan-only`, `DETAIL=disks-changed`.
  - The TUI shows the changes and offers `R`, which rescans and re-plans. It keeps an answer only for the same disk (name, size and serial), and asks about a new unconfirmed one.
  - A plan without a record is refused.
- Enumerate block devices excluding removable boot media (`/sys/block/*/removable`), CDROMs, and dm-crypt devices.
- For each disk: gather `model` (the full ATA model from `device/vpd_pg89` when present, since a SATA disk's `device/model` is cut to 16 characters, #336; else `device/model`), `size`, `rotational` (from `/sys/block/X/queue/rotational`), `logical/physical sector size`, `serial`, and whether NVMe.
  - The serial is read where each bus puts it, in order: `/sys/block/X/serial` (virtio-blk), `device/serial` (NVMe), then the Unit Serial Number VPD page `device/vpd_pg80` (SCSI, SAS, SATA). An empty file does not hide a later one. Until 0.32.2 only `device/serial` was read, so only NVMe disks had a serial (task queue item 53; notes/2026-11-12T014614Z-disk-serial-experiment.md). R-D3's disk identity depends on it.
- Group disks into **SSDs** and **HDDs**, then bucket them by approximate size (≤1% tolerance).
- **Disk class [R-S3, R-S4]** (`disk_class.py`; plans/2026-11-07T161535Z-ssd-model-name-design.md):
  - The class is the kernel's `rotational`, unless the user answered for the disk (`--ssd`/`--hdd`, the TUI's start-up question or its `T` toggle). The answers are applied to the inventory before planning, so the planner is unchanged; the plan records them as `disk_classes`.
  - A non-NVMe disk reported as rotating with "ssd" (any case) in its model is **unconfirmed** until answered.
  - A run that would touch the disks stops first while one is unconfirmed (provisioning, installing, a forced cleanup, which runs even with `--plan-only`, or explicit `--partition-boot`/`--partition-lvm`, which now run after the stop; Codex on #335): it records `REASON=disk-class-unconfirmed` in `auto-install-status` and exits 3. The boot service reports that as `STATE=plan-only`, `DETAIL=disk-class-unconfirmed` (not a failure), and the login notice says how to answer. `--plan-only` and `--dry-run` print the plan with a note.
  - The TUI asks about each unconfirmed disk at start ([S]SD or [H]DD only), and `T` lists every disk with its class (the kernel's or the user's) and switches the one picked (paged to fit the window, `N`/`P`), then plans again (discarding manual plan edits). A list rather than the focused row: the detailed and compact layouts focus a disk's rows on its LVs, VGs or arrays (Codex on #335).
- **Equal-size requirement:** Only disks in the same bucket form a RAID set. Larger disks are not truncated down; outliers are excluded unless explicitly overridden.

### 7.2 RAID plan selection
- **SSD group (per size bucket):**
  - If **count ≥2**: default **RAID0**; in `careful` mode ⇒ **RAID1** (if exactly 2) or **RAID10** (if ≥4 even). If odd and `careful`, prefer RAID1 across two + hot-spare; leave extras unused.
  - If **count =1**: no md, single PV for `main`.
  - **Naming:** the size bucket with the greatest total capacity becomes **VG `main`**; additional SSD buckets are named `main_1`, `main_2`, … and are left unmounted.
  - **Default tier:** SSD capacity drives `main`; when no rotating storage exists, `main` may also host the fallback swap LV if sufficient space remains after primary allocations.
- **HDD group (per size bucket):**
  - **Swap mirror first:** If **≥2** present, allocate **two equal-size disks** for a small **RAID1** md device dedicated to swap (capacity sized per config; defaults 2 x RAM). This device becomes **VG `swap`** (LV `swap`). Remaining capacity on those disks still contributes to data.
  - **Data array next:** With remaining disks, choose level: **2 ⇒ RAID1**, **3–5 ⇒ RAID5**, **≥6 ⇒ RAID6**. This md becomes PV for **VG `large`**.
  - **Naming:** the largest HDD bucket forms **VG `large`**; additional buckets are named `large_1`, `large_2`, … and remain unused.
  - **Fallbacks:** If insufficient HDDs for a swap mirror, create VG `large` from available HDDs and put the swap LV there. With no rotating tier available, place the swap LV on `main` provided it can accommodate the configured size; otherwise skip swap.

### 7.2.2 Degraded-array reports on the installed system [R-S7]
- pre-nixos writes `pre-nixos-raid-alerts.nix`, `pre-nixos-md-status.sh` and `pre-nixos-md-event.sh` into the target's `/etc/nixos` and imports the module (task queue item 49, #344). The reference installed systems import the same module.
- `environment.loginShellInit` runs the status script, which reads `/proc/mdstat` and prints a warning for each array with fewer active devices than members (with any recovery progress), or that is inactive. It prints nothing otherwise and never fails.
- `boot.swraid.mdadmConf = "PROGRAM <event script>"` replaces `MAILADDR root`: the installed system has no sendmail, so the mail failed and a degraded array went unnoticed.
  - Fail, FailSpare, DegradedArray, DeviceDisappeared and SparesMissing are logged at `crit` (tag `mdadm-alert`) and broadcast with `wall`.
  - Other events are logged at `info`.
- mdadm's `mdmonitor-oneshot.timer` (the daily "Reminder for degraded MD arrays") is enabled; NixOS ignores its `[Install]` section.

### 7.2.1 Existing arrays at boot [R-S5]
- The boot image masks mdadm's `mdadm-last-resort@` timer and service, both in its initrd and in its system. Stock NixOS starts an array still missing members after 30 s (`mdadm --run`). That marks the absent members missing in the others' superblocks for good, so a member that appears late (an HBA disk at 68 s on the user's PC) is dropped, also on the installed system (#344).
- Complete arrays still assemble through udev's incremental assembly. An incomplete one stays inactive until its members arrive, or until someone runs `mdadm --run`.
- The installed system keeps the stock behaviour: it is the user's system, and its initrd loads its own controllers' drivers.

### 7.3 Partitioning scheme (GPT)
- **Per-disk layout:** every participating disk receives a GPT with a single data partition sized to the available capacity. The boot disks (those of VG `main`, or under x86 legacy BIOS the set chosen in §7.6.0) also get an EFI System Partition (FAT32, label `EFI`, or `EFI2`, `EFI3`, … on further members) before the data slice. On x86 a 1 MiB BIOS boot partition (EF02) comes first (§7.6.0, R-B4).
- **ESP size [R-B3]:** 3% of the disk, MiB-aligned, at least 1 GiB and at most 4 GiB (`planner.efi_partition_size`). Disks of 33 GiB or less get 1 GiB; disks of about 133 GiB or more get 4 GiB. Each generation on `/boot` takes about 200 MB, so 4 GiB holds about 20, extlinux's default `configurationLimit`. systemd-boot has no default limit, so on x86 a full ESP is still possible (`docs/task-queue.md` item 32).
  - When `main` is an array, every member's ESP has the same size, taken from the smallest member, so the ESPs stay interchangeable copies.
  - The planner records the size on each `efi` partition of the plan, and the disko layout takes it from there; an ESP without a size is an error, not a default.
  - Design debate: `plans/2026-10-30T123513Z-esp-size-design.md`.
- **Partition types:** data partitions destined for md arrays are flagged `linux-raid`; others are marked `lvm`. The final partition on each disk feeds either a RAID array or an LVM PV directly.
- **Fallbacks:** if no rotating mirror exists for swap, the HDD capacity is assigned to VG `large` and swap falls back to that VG; with no rotating tier, swap may be placed on `main` when free space permits.

### 7.4 LVM layout
- **VGs:** `main`, `swap` (if present), `large` (if present). Additional SSD/HDD buckets are created as `main_1`, `large_1`, etc., and left without logical volumes.
- **LVs:**
  - `main/slash` sized at a fixed 50 GiB for the root filesystem.
  - `main/home`, created when `main` has free space, mounted on `/home` and sized to **16 GiB or one quarter of the remaining space**, whichever is smaller and extent-aligned.
  - Swap: `swap/swap` on VG `swap`; fallback hierarchy: `large/swap` on VG `large`, else `main/swap` on VG `main` when capacity permits.
  - When the dedicated `swap` VG still has extents free after provisioning swap, it also hosts:
    - `swap/var_tmp`, default size equal to the swap LV.
    - `swap/var_log`, default size 4 GiB or the swap LV size, whichever is smaller.
  - Bulk: `large/data` receives 100 GiB by default when a `large` VG exists.
- **Extent safety margin:** allocations avoid consuming the final one or two extents of a VG so follow-up provisioning remains possible.
- **No slivers [R-L1]:** an LV that does not fit gets what is left, but an optional one (`home`, swap, `var_tmp`, `var_log`, `data`) gets none at all below `OPTIONAL_LV_MINIMUM` (1 GiB), or below its request if that is smaller. `slash` is required, and exempt.
  - Before 0.32.3, a nearly full VG gave one 4 MiB extent: e.g. `main/swap` on two 4 GiB SSDs, `large/data` when swap had filled a small `large` (task queue item 11).

### 7.5 Filesystems (ext4)
- Mount options: `relatime`. For SSDs, optional `discard=async`. `/var/tmp` inherits the default ext4 mount and is fixed to mode `1777` via a post-apply command.

### 7.6 UEFI bootloader
- Install **systemd-boot** into ESP by default. Fallback to GRUB-UEFI if firmware quirks detected.

### 7.6.0 x86 firmware mode [R-B1, R-B4]
- The ISO boots under UEFI and under legacy BIOS, and the installed system boots the same way.
- **The mode is detected at install time** (`/sys/firmware/efi`), because one ISO serves both kinds of machine. It then becomes an explicit boot kind (`boot_platform.effective_setup`):
  - `nixos-default` under UEFI, with the loader chosen by `nixos-generate-config` (systemd-boot);
  - `x86-bios-grub` under legacy BIOS.
- **Layout (`boot_layout.BootLayout`):** on x86 the boot disks get a 1 MiB BIOS boot partition (EF02) as **partition 1**, the ESP as partition 2, and the data as partition 3.
  - EF02 comes first because disko creates it first: some BIOSes require it there.
  - It is added under UEFI too, so a disk boots after moving between modes.
  - The Pi keeps the ESP as partition 1.
- **Boot disks under legacy BIOS:** the first BIOS-bootable (non-NVMe) set, in this order:
  - `main`;
  - the other SSD groups;
  - `swap`, which is the user's old practice;
  - `large`.
  - The root stays on NVMe if `main` is NVMe. The plan records the choice in `plan["boot"]`.
- **Loader:** `/etc/nixos/pre-nixos-boot.nix` (template `boot-x86-bios-grub.nix`) forces GRUB on, `efiSupport` off and systemd-boot off. It sets `grub.devices` to the boot disks' `/dev/disk/by-id` paths (WWN preferred).
  - Every copy loads from `/boot`, the first boot disk's ESP; keeping the others in sync is not done yet.
  - The ISO carries `pkgs.grub2`, so BIOS installs work offline.
- **Refusal:** under legacy BIOS with no BIOS-bootable disk (NVMe only), an auto-install is refused **before** any storage is provisioned. It records `REASON=bios-unsupported` and announces it on every console. `--install-now` is refused the same way.
- **Design:** `plans/2026-10-31T010024Z-x86-bios-support-plan.md`. Task queue item 33.

### 7.6.1 AArch64 (Raspberry Pi 4 / CM4) installed bootloader [R-B1, R-B2]
- **Chain:** EEPROM (`BOOT_ORDER`, NVMe first) → stock `start4.elf`/`config.txt` → **NVMe-capable U-Boot** → `bootflow scan` (`nvme` first) → `/boot/extlinux/extlinux.conf` → NixOS kernel/initrd (md + LVM root).
- **Why a modified U-Boot:** nixpkgs' `ubootRaspberryPi4_64bit` has no NVMe driver and scans `mmc` first, so it would boot the SD card. Ours (`nix/uboot-rpi4-nvme.nix`) adds only `CONFIG_NVME_PCI=y` and puts `nvme` first in `boot_targets`.
- **Layout:** unchanged from x86. Partition 1 is a vfat (EF00) on `/boot`, sized as in §7.3 (R-B3), and it holds the firmware files beside `extlinux/` and `nixos/`.
- **Device tree:** the firmware's, which carries `config.txt`'s `dtparam`/`dtoverlay`. The installed system sets `boot.loader.generic-extlinux-compatible.useGenerationDeviceTree = false`, so `extlinux.conf` has no `FDTDIR` line and U-Boot keeps the firmware's tree (task queue item 61). Before 0.34.2 this held only because U-Boot's fdtdir lookup failed on every boot.
- **Firmware files:** built by `nix/rpi4-nvme-firmware.nix`, which runs the stock `sdImage.populateFirmwareCommands` and then swaps in our U-Boot.
  - pre-nixos copies them to `/mnt/boot` after disko and before `nixos-install`.
  - For a manual install, run `pre-nixos-install-boot-files`.
- **Installed network:** systemd-networkd only. `/etc/nixos/pre-nixos-network.nix` forces off the NetworkManager that `nixos-generate-config` enables; otherwise `lan` would hold two DHCP leases (#326). This applies to every platform.
- **Loader and initrd:** a separate module, `/etc/nixos/pre-nixos-boot.nix`, imported from `configuration.nix`, forces `boot.loader.grub.enable = false`, `systemd-boot.enable = false` and `generic-extlinux-compatible.enable = true` (`lib.mkForce`). It is not in the managed block, because `nixos-generate-config` sets some of the same attributes in `configuration.nix`, and a second definition in one file is a parse error (#320). The same module adds `pcie-brcmstb` and `nvme` to the initrd: the root is behind the BCM2711's PCIe bridge, whose driver is a module that `nixos-generate-config` cannot detect (#323). The GRUB serial lines are x86 only.
- **Platform input:** declared by the image (`services.pre-nixos.installedBoot`, exported as `PRE_NIXOS_INSTALLED_BOOT`), not detected at run time.
- **Design debate:** `plans/2026-10-19T132321Z-aarch64-item8-installed-bootloader-design.md`.
- **Boot-order check [R-B2]:**
  - Before installing, pre-nixos reads the running bootloader's configuration through the device tree's `blconfig` nvmem device. It never writes the EEPROM.
  - It refuses to install (`REASON=boot-order`, broadcast on every console) unless the disk behind `/mnt/boot` is NVMe and NVMe comes before SD in `BOOT_ORDER`. An unreadable or conditional `BOOT_ORDER` is also refused.
  - The refusal names a value to set. `pre-nixos-install-boot-files` runs the same check, and `--ignore-boot-order` overrides it.
  - Design: `plans/2026-10-20T031948Z-aarch64-item9-boot-order-check-design.md`.

### 7.7 NIC identification & rename to `lan`
- Detect interfaces with carrier=1 via `/sys/class/net/*/carrier`.
- Rank by **speed** (ethtool), then PCI order.
- Select top candidate; persist rename to `lan` via udev/systemd.
- Bring `lan` up with DHCP; log assigned IP.
- This runs once per boot. A manual `pre-nixos` or `pre-nixos-tui` run later in the same boot reuses the result, recorded in `/run/pre-nixos/lan-configuration.json`, while `lan` still exists with the recorded MAC address and the recorded files exist. It does not bounce the link or wait again for DHCP (up to 60 s on a network that gives no lease). Nothing is recorded when no NIC had a carrier, so a later run looks for a link again.

### 7.7.0 The installed system's network unit [R-N4]
- The managed block sets `networking.interfaces.lan` (`useDHCP`, or `ipv4.addresses`), and for a static address also `networking.defaultGateway` and `networking.nameservers`. NixOS turns these into one `40-lan.network`, matched by `Name=lan`.
- The link unit `systemd.network.links."10-lan"` matches the NIC's MAC address and names it `lan`.
- No `systemd.network.networks` is declared. A declared `lan.network` was shadowed by `40-lan.network`, since networkd applies only the first matching unit by name, and it was dead until 0.32.1 (task queue item 52; plans/2026-11-11T225033Z-installed-network-unit-design.md).
- The flake check `installed-network-units` evaluates the block as pre-nixos writes it (golden files in `tests/fixtures/managed-block`) and requires exactly one `.network` unit with the settings.

### 7.7.1 Install waits for the network [R-I1]
- `network.installer_network()` reads `lan`'s IPv4 address and default gateway (`NetworkReadiness`).
- `install.auto_install` takes an `InstallTrigger`. `AUTOMATIC`, the default (boot service, `pre-nixos`, TUI Apply), is skipped with `REASON=no-network` unless both are present. It runs after the execution checks and before anything on `/mnt` is touched. `REQUESTED` (`--install-now`, TUI `N`) prints a warning and proceeds.
- The login notice and the TUI's Apply summary say what is missing and how to continue. A cache is not probed: reachability depends on DNS and firewall policy at that moment (user decision, option b, 2026-11-09).

### 7.7.2 The installer adopts the static settings [R-N1, R-N2, R-N3]
- `pre_nixos/installer_network.py` writes `/run/systemd/network/10-lan-static.network` (matched by MAC address, else `Name=lan`; `DHCP=no`, `Address`, `Gateway`, `DNS`), then runs `networkctl reload` and `networkctl reconfigure lan`. The name sorts before the boot's `20-lan.network`, so networkd prefers it, and it is gone at reboot.
- `decide(mode, readiness)`: `auto` applies only when `lan` has no IPv4 address; `yes` always; `no` never. The TUI's `[C]` asks in `auto`'s case (default yes). The CLI takes `--installer-network auto|yes|no`.
- `InstallNetworkConfig.dns` defaults to the gateway (`--install-dns`, a DNS prompt in `[C]`). Saved settings from before have none, and load with the gateway.
  - The managed block writes `networking.nameservers`, which reaches `systemd-resolved`'s `resolved.conf`.
  - Not `networkConfig.DNS`: NixOS turns `networking.interfaces.lan` into `40-lan.network`, which shadows the declared `lan` unit (task queue item 52).
- A blank address in `[C]` (DHCP) removes the unit and reconfigures `lan`.
- `apply` and `remove` act only with `PRE_NIXOS_EXEC=1`, and `--dry-run` only prints; otherwise the CLI and the TUI say the installer is unchanged.
- Design: `plans/2026-11-11T183853Z-installer-static-network-design.md` (task queue item 41).

### 7.8 SSH exposure
- Install built-in `authorized_keys` for root and harden `sshd_config` to disable password logins while preserving the root password for console access.
- The OpenSSH service remains disabled during boot and is started only after this hardening step.
- Announce IP + fingerprint via log fan-out.

### 7.8.1 Site settings (root key, auto-install) [reqs §2.7]
- Build-time settings come from a **site**: a directory outside git (anywhere, or the gitignored `site/`) holding `pre-nixos-site.nix` (`{ rootKey = ./root_key.pub; autoInstall = true; }`).
- It reaches a **pure** build as the flake input `site` (`--override-input site path:<dir>`), or as `lib.mkBootImage { format = "iso" | "sd"; site = <dir>; }` from a flake of the user's own. The same applies to every image.
- Settings are typed: an unknown name or a wrong type is an evaluation error.
- One resolved value builds the package (the embedded key) and sets the module options, so the two cannot disagree.
- The site is the only source [R-A3]. The legacy `PRE_NIXOS_ROOT_KEY` / `PRE_NIXOS_AUTO_INSTALL` build variables were removed (task queue item 57, user decision 2026-11-16); set during an `--impure` evaluation, they are an evaluation error naming the site setting that replaces them.
- Design: `plans/2026-10-21T135252Z-site-settings-pure-images-design.md`.
- `rootHashedPassword` (R-A1, R-A2): a crypt hash, validated against NixOS's Modular Crypt Format pattern at evaluation, and by libxcrypt itself when the package is built (parameters and digest length). It is embedded in the package and written as `users.users.root.hashedPassword`. Before `nixos-install`, root's field in an existing `/mnt/etc/shadow` is set to it too: with mutable users NixOS applies the hash only to a new entry, so a reinstall would keep root locked. The installer keeps its empty console password. Design: `plans/2026-11-10T140423Z-root-password-design.md`.

### 7.8.2 SD image root filesystem headroom [R-P3]
- nixpkgs' `make-ext4-fs.nix` builds the SD image's root filesystem with `mkfs.ext4 -d`, shrinks it with `resize2fs -M` and adds 16 MiB. The shrink drops whole block groups with their inodes, so the free inodes left are a lottery (49 of 258048 at 0.33.1).
- The stock `expand-root-partition` service grows the filesystem only in stage 2. Stage-1 activation and Switch Root write to it before that, and failed on the CM4 and in the AArch64 VM test with ENOSPC (#364).
- `nix/sd-root-headroom.sh`, as `sdImage.preBuildCommands` (the stock hook), grows the root filesystem image by 256 MiB, adding block groups with their inodes. It fails the build unless at least 8192 inodes and 128 MiB are free (0.33.2: 16177 inodes, 328 MiB). The boot chain and consoles (R-P2) are unchanged.
- Rejected:
  - growing the partition in the initrd before activation (it changes the stock boot order and writes to the card earlier);
  - building the filesystem ourselves (a fork of nixpkgs' builder).

### 7.8.3 Installer initrd emergency shell [R-A4]
- `boot.initrd.systemd.emergencyAccess = true` in the installer module, so a stage-1 failure drops to a root shell on `/dev/console` (the primary console, R-C2) without a password. NixOS's default locks it ("Cannot open access to console, the root account is locked", #364).
- The ISO already had it from nixpkgs' installation-CD profile; the SD installer did not.
- No site override (user, 2026-12-02): anyone at the console can already log in as root without a password in stage 2, so locking stage 1 alone protects nothing. If an installer ever gets a console password, the initrd shell should take the same hash (`emergencyAccess` accepts one).
- The installed system is unchanged.

### 7.9 Outputs
- `/var/log/pre‑nixos/plan.json` — full machine‑readable plan.
- `/var/log/pre‑nixos/disko-config.nix` — declarative layout for the disko CLI (generated from the plan's `disko.devices`).
- `/var/log/pre‑nixos/actions.log` — stepwise logs.
- `/mnt/etc/nixos/pre‑generated/` — config snippets:
  - `hardware‑disk.nix` (by‑label mounts, mdadm arrays, LVM VGs/LVs).
  - `network‑lan.nix` (udev rename → `lan`, DHCP on `lan`).
  - `bootloader.nix` (systemd‑boot config).
- Optional `post_apply_commands` list to capture follow-up shell commands (e.g., `chmod 1777 /mnt/var/tmp`) executed immediately after Disko completes.

### 7.10 Disko orchestration
- The planner promotes its internal partition/array/VG/LV graph into a `disko.devices` attrset. Physical disks become `disk.<name>` entries with GPT partitions; EFI partitions gain FAT32 filesystems and only the primary ESP is mounted at `/boot`.
- RAID sets map to `mdadm.<name>` with integer `level` values and `content = { type = "lvm_pv"; vg = "…"; }` so Disko turns arrays directly into PVs. Single devices stay as `lvm_pv` content on their partitions.
- LVM volume groups surface as `lvm_vg.<name>.lvs`. Logical volumes render as either `filesystem` (ext4, `relatime`, mountpoints such as `/`, `/home`, `/var/tmp`, `/var/log`, and `/data`) or `swap` content. This mirrors today's manual mkfs/mkswap labelling policy.
- After Disko runs, the applier iterates over any `post_apply_commands` and executes them in order, logging each invocation.
- The applier serialises the structure via `builtins.fromJSON` to keep the config legible, then shells out to Disko to execute the destroy/format/mount pipeline in one idempotent step.
- **Storage erasure + metadata handling:** The pre-confirmation storage cleanup now builds a single global graph from `lsblk` (plus `pvs/vgs/lvs` and `losetup`) so shared stacks (md/LVM/loops) are handled once. It walks the reachable forest **leaf-to-root**, unmounting/swapoff → LV deactivate → VG deactivate → md stop → dm/crypt/loop detach, and then **destroys LVM metadata** (`lvremove -fy`, `vgremove -ff -y`, `pvremove -ff -y`), **md metadata** (`mdadm --zero-superblock`), and remaining signatures (`wipefs`). Root devices then receive GPT zap + reread + optional discard/shred + final `wipefs`. Partition refresh failures and wipefs errors capture diagnostics for RCA instead of silently skipping work. The applier runs this full graph cleanup before the first Disko invocation and repeats it after a Disko failure to guarantee idempotent retries even when stale metadata reassembles arrays between attempts.

---

## 8) State Machine / Flow
1. **Early boot:**
   - GRUB and the kernel are configured with `console=ttyS0,115200n8 console=tty0` so serial output is available with a local fallback.
   - **Primary console [R-C2]:**
     - Set by the site setting `primaryConsole = "serial" | "display"`. The default is serial on the SD image and display on the ISO.
     - Serial primary appends `console=ttyS0,115200n8` once more, because the kernel prefers a repeated `console=` (verified in QEMU).
     - The installed system inherits it through R-C1.
     - **Variants:** the flake builds `bootImageSerial` (ISO) and `bootImageSdDisplay` (SD) with the other console, overriding the site (`lib.mkBootImage { primaryConsole; }`). A non-default console is named in the image file: `-serial`/`-display` after the commit (user request, 2026-10-31).
     - Design: `plans/2026-10-23T022949Z-primary-console-design.md`.
   - Parse kernel args; detect available consoles from `/proc/consoles` and `/proc/cmdline`.
   - Start a `getty` on the primary serial console to allow logins.
   - Establish **non-blocking log fan-out**: log to journald, append to `/var/log/pre-nixos/actions.log`, send to `dmesg`, and write to the kernel console (e.g., `printf ... > /dev/console` with timeouts).
   - If no serial console is present/connected, skip console writes silently; never fail the step on serial errors.
   - Mount boot media read-only; import config file if present.
2. **Network stage:** probe carriers; choose NIC; write persistent rename → `lan`; start DHCP; if a root key is present, run `secure_ssh` to harden configuration and start `sshd`; otherwise leave `sshd` disabled; print IP via logging fan-out (serial best-effort/time-bounded).
3. **Discovery:** enumerate disks; compute candidate RAID groups, and write a plan without modifying any disks.
4. **Apply plan (manual):**
   - After operator review (e.g., via `pre-nixos-tui`, which shows the current IP or a status message), confirm boot target (SSD/NVMe) and acknowledge the wipe gate.
   - The planner's `disko.devices` map is rendered to `/var/log/pre-nixos/disko-config.nix` using `builtins.fromJSON` so humans can audit the intended layout.
   - `pre-nixos` probes `disko --help` to decide between the legacy `--mode disko` path and the newer combined `--mode destroy,format,mount` invocation (adding `--yes-wipe-all-disks` only when supported) before running the command against `/var/log/pre-nixos/disko-config.nix`. Disko orchestrates GPT creation, mdadm arrays, LVM VGs/LVs, filesystem formatting, swap provisioning, and mounts everything relative to `/mnt`.
   - Disko's stdout/stderr are streamed through the usual log fan-out; failures bubble up as a single error surface.
5. **Mount target:** `/mnt` tree; generate NixOS config stubs; install bootloader into ESP (if `pre.autoinstall=1`, also run `nixos-install`).
6. **Ready:** leave SSH up; write artifacts; emit summary through log fan-out (serial best-effort/time-bounded).

---

## 9) Detailed Algorithms (pseudocode)
```text
function choose_lan():
  candidates = []
  for if in list_interfaces():
    if carrier(if) == 1:
      candidates.append((speed(if), pci_path(if), mac(if), if))
  if not candidates:
    pick = first_available()
  else:
    pick = max(candidates)  # by speed, then pci order
  write_udev_rules(mac(pick) -> name 'lan')
  ip = dhcp_up('lan')
  print_log("LAN=lan IP=" + ip)

function plan_storage(mode):
  disks = enumerate_disks()
  groups = group_by_rotational_and_size(disks)
  ssd_md = decide_ssd_array(groups.ssd, mode)
  hdd_md = decide_hdd_array(groups.hdd)
  plan = {ssd_md, hdd_md, partitions, vgs, lvs}
  plan.disko = plan_to_disko_devices(plan)
  return plan

function apply_plan(plan):
  cfg_path = "/var/log/pre-nixos/disko-config.nix"
  write_file(cfg_path, render_disko(plan.disko))
  mode, can_wipe = detect_disko_mode()
  cmd = ["disko", "--mode", mode, "--root-mountpoint", "/mnt", cfg_path]
  if can_wipe and mode == "destroy,format,mount":
    cmd.insert(3, "--yes-wipe-all-disks")
  run(" ".join(cmd))
  gen_nixos_stubs(plan)
```

---

## 10) Idempotency & Safety
- **Dry‑run (`pre.plan.only=1`)** prints plan and exits.
- **Guard rails:** refuse to operate on disks matching “boot media” or USB vendor IDs; require explicit `pre.mode=force` to touch nonempty arrays; serial I/O always non-blocking.
- **Re‑entrancy:** if md/VG/LV exist and match plan, skip creation; verify labels and mounts; regenerate stubs idempotently.

---

## 11) Risks & Mitigations
- **NIC mis‑selection:** multiple live links. *Mitigation:* speed‑first heuristic + optional `pre.lan.mac=` override.
- **Mixed disk sizes:** arrays only with equal-size disks.
- **No HDDs:** swap falls back to SSD (VG `main`) if capacity allows; otherwise swap is omitted.
- **UEFI quirks:** some firmware rejects 1 GiB ESP. *Mitigation:* configurable ESP size; GRUB fallback.
- **Serial issues:**  all serial writes wrapped in timeouts and error-ignored; logging always has alternative sinks (journald/file/dmesg).

---

## 12) Alternative Framings (Problem) & Solution Structure
**Framings (problem‑space):**
- *F1.* "Zero‑touch base‑image bring‑up" — treat as appliance: network first, then storage.
- *F2.* "Deterministic storage compiler" — emphasize plan generation & reproducibility; apply step is mechanical.

**Solution structure via Separation of Concerns:**
- **SOC‑1 Network identity** (choose & persist `lan`).
- **SOC‑2 Storage planning** (pure decision engine from inventory → plan).
- **SOC‑3 Storage execution** (idempotent applier).
- **SOC‑4 System hand‑off** (mount + config stubs + optional autoinstall).

---

## 13) Implementation Outline
- **Language:** POSIX shell + small Go/Rust helper for robust discovery (JSON output); or Python 3 if available.
- **Artifacts:**
  - `/usr/local/sbin/pre‑nixos` (entrypoint)
  - `/usr/local/lib/pre‑nixos/plan` (planner)
  - `/usr/local/lib/pre‑nixos/apply` (applier)
  - `/etc/udev/rules.d/90‑lan‑rename.rules` + `.link`
  - `/mnt/etc/nixos/pre‑generated/*.nix`
- **Key commands:** `disko` (destroy/format/mount), `udevadm`, `ip`, `ethtool`.

### TUI visualisation & interaction

- **Data sources:**
  - `planned` lane renders straight from the planner output (current behaviour) so the operator sees the intended end state.
  - `existing` lane is populated by extending `inventory` with a `describe_existing_layout()` helper that walks `lsblk`, `mdadm --detail`, and `lvs` to build the same disk→array→VG→LV hierarchy for already-present storage. When no layout exists the view collapses to “(no recognised storage)” so the toggle remains usable on blank hosts.
  - Both snapshots share a normalised schema (disks, partitions, arrays, VGs, LVs) so the UI can diff them cheaply and highlight mismatches.
- **Screen anatomy:** retain the top status bar (`IP: <value>` or diagnostic) and bottom action strip, and insert a two-line legend just under the header with glyph/colour hints (■ SSD, ● HDD, ☐ EFI, ≡ RAID, underline = live device).
- **Four-column canvas:** centre of the screen shows a left-to-right flow — `Disks/Partitions → md arrays → VGs → LVs`. Each disk row nests partition blocks like `[☐ EFI][■ nvme0n1p2]`; md boxes sit in the second column with connectors (`┐┴┘`) leading to their source partitions; VGs and LVs indent accordingly. This matches the textual sketch shared during design debate and keeps relationships obvious even without vertical pipes.
- **Adaptive density & layout probe:**
  - Each refresh runs the layout engine once off-screen to discover the bounding box (required width and height) for the current dataset and focus state. The renderer picks the richest profile that fits inside the live `curses.getmaxyx()` result, so the decision accounts for both terminal size and how much storage hierarchy needs to be drawn.
  - Profiles degrade progressively: **detailed** renders per-partition blocks and every LV row; **compact** collapses partitions into single-segment summaries and abbreviates LV metadata; **minimal** collapses non-focused subtrees into counts ("VG main → 3 LVs"). The dry-run buffer is reused for the final paint to avoid duplicate work.
  - If even the minimal profile would overflow, the view automatically elides the lowest-priority rows (e.g., non-focused offline disks) and surfaces a status hint so the operator knows detail was suppressed. Manual resizing triggers a re-probe, letting detail reappear when space allows.
- **Existing vs planned toggle:**
  - `Tab` (or `v`) switches between `Existing` and `Planned` snapshots; the header shows the active state (`View: Planned` / `View: Existing`).
  - When a component differs between states (e.g., md level mismatch, missing LV, stale partition), the planned view annotates it with a right-margin badge (`← missing on disk`, `← level differs`). The existing view shades non-planned components dimly so the operator can spot cruft before applying.
  - The toggle preserves the current focus anchor and any enforced zoom on that branch so operators can compare the same subtree across states even on constrained consoles.
- **Focus, pan, and zoom:** arrow keys move a focus cursor and pan the canvas to keep the focused row visible; `Enter` toggles expansion of that subtree. Pressing `z` zooms relative to the focus by forcing the detailed profile for the focused branch (and its ancestors) or returning it to the automatic profile, so operators zoom on top of the current pan position instead of flipping the entire screen at once.
- **Action integration:** existing hotkeys remain (`E` edit plan, `S` save, `L` load, `A` apply, `Q` quit). Apply always works on the planned snapshot; attempting to apply while the existing view reveals blockers (e.g., foreign md arrays) prompts the operator to wipe/resolve them first.
- **Colour/signalling:** degrade states (md arrays rebuilding, missing members) inherited from inventory are rendered in yellow/red. Planned-only items render in cyan so operators can tell they do not yet exist. When the plan matches reality the two views converge, reinforcing idempotency.
- **Reference mocks:** Concrete ASCII frames for detailed, compact, and minimal layouts live under `docs/tui-mockups/`. They cover mixed-tier plans, 80×24 minimal rendering, and existing-vs-planned toggles with mismatch cues, giving implementers copy-ready targets.

---

## 14) Configuration Snippets (generated)
**`hardware‑disk.nix` (sketch):**
```nix
{ ... }:
{
  fileSystems."/" = { device = "LABEL=slash"; fsType = "ext4"; options = [ "relatime" ]; };
  fileSystems."/home" = { device = "LABEL=home"; fsType = "ext4"; options = [ "relatime" ]; };
  fileSystems."/var/log" = { device = "LABEL=var_log"; fsType = "ext4"; options = [ "relatime" ]; };
  fileSystems."/var/tmp" = { device = "LABEL=var_tmp"; fsType = "ext4"; options = [ "relatime" ]; };
  fileSystems."/data" = { device = "LABEL=data"; fsType = "ext4"; options = [ "relatime" ]; };
  swapDevices = [ { device = "/dev/disk/by-label/swap"; } ];
  boot.loader.systemd-boot.enable = true;
  boot.supportedFilesystems = [ "ext4" ];
}
```

**`network‑lan.nix` (sketch):**
```nix
{ ... }:
{
  networking.usePredictableInterfaceNames = true;
  systemd.network.enable = true;
  networking.interfaces.lan.useDHCP = true;
}
```

---

## 15) Test Plan / Matrix
- T1: NVMe only → `main`; swap LV on `main` if capacity meets configured size, otherwise omit.
- T2: Two same size SSDs → RAID0/1; swap LV on `main` if capacity meets configured size, otherwise omit.
- T3: Two same size HDDs + SSD → HDD RAID1 → VG `swap`; SSD → `main`.
- T4: Four same size HDDs + SSD → HDD RAID6 → `large`; SSD → `main`.
- T5: Four same size HDDs + two smaller (like-size) HDDs + SSD → HDD RAID6 → `large`; HDD RAID1 → `swap`; SSD → `main`.
- T6: Heterogeneous HDD sizes → only disks in the same size bucket are assembled; others left unused. Verify planner refuses mixed-size arrays.
- T7: Re-run → no destructive actions.
- T8: No NIC cable → fallback + log warning.
- T9: No serial console present or disconnected/blocked serial device → all steps complete without hang; logs present in journald and file; serial emits skipped or time-bounded.

---

## 16) Acceptance Criteria
- On supported hardware, booting the image automatically yields: lan with DHCP; SSH reachable with provided keys; /mnt has labeled ext4 FS per plan; swap provided when a rotating tier exists (VG `swap` preferred, fallback `large/swap`) or, if only SSD/NVMe are available and capacity allows, via `main/swap`; config stubs exist; serial console shows summary. No prompts before SSH.
- Serial-safe: absence of a serial console or a disconnected/blocked tty never causes a hang or failure; messages still reach journald and the action log.

---

## 17) Open Questions [answered]
- Need separate `/boot` ext4 partition? [no]
- Standardize on systemd-networkd? [yes]

---

## 18) Next Steps
- Validate planner on diverse hardware configurations (single SSD, SSD+HDD pairs, larger HDD farms).
- Implement reference plan generator (Go or Python).
- Implement apply with dry-run support and idempotency checks.
- Add CI integration with QEMU/KVM to validate on virtual hardware.
