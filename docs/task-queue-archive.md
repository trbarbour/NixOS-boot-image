# Task queue archive

Closed task-queue items, kept verbatim with their full history when they leave `docs/task-queue.md`. Each section says when and why it was closed; the reason is also in the queue's Recently Completed list.

## Closed by the queue audit of 2026-11-12

1. **Harden BootImageVM diagnostics.**
   - Keep improving the login helper so root escalation transcripts and serial output are captured automatically on failure.
   - Collect `journalctl -u pre-nixos.service -b` and `systemctl status pre-nixos` whenever provisioning or DHCP waits time out, and emit ISO metadata (store path, hash, root key fingerprint) in logs.
   - 2025-10-24T03-23-43Z session emits a structured metadata block at harness startup and mirrors it in assertion failures for provenance tracking.【F:docs/work-notes/2025-10-24T03-23-43Z-boot-image-vm-metadata-log.md†L1-L15】【F:tests/test_boot_image_vm.py†L273-L343】
   - 2025-10-24T03-50-00Z harness sessions now persist their metadata to `metadata.json`, and manual debug utilities reuse the same structure when exporting artefacts.【F:tests/test_boot_image_vm.py†L249-L395】【F:scripts/manual_vm_debug.py†L19-L218】【F:scripts/collect_sshd_dependency_audit.py†L18-L216】【F:scripts/collect_sshd_pre_nixos_debug.py†L183-L305】
   - 2025-10-24T04-30-00Z timeout handlers persist captured systemd and journal output as diagnostic artefacts and manual exports copy the diagnostics directory for postmortem analysis.【F:docs/work-notes/2025-10-24T04-30-00Z-boot-image-diagnostic-artifacts.md†L1-L18】【F:tests/test_boot_image_vm.py†L715-L833】【F:scripts/collect_sshd_pre_nixos_debug.py†L279-L312】
   - 2025-10-24T05-45-00Z metadata now catalogues every diagnostic artifact and timeout handlers collect `lsblk`, `networkctl status`, and `systemctl list-jobs` outputs for richer postmortems.【F:docs/work-notes/2025-10-24T05-45-00Z-boot-image-diagnostic-artifact-catalog.md†L1-L18】【F:tests/test_boot_image_vm.py†L249-L381】【F:tests/test_boot_image_metadata.py†L1-L76】
   - 2025-10-24T06-30-00Z root escalation failures now emit dedicated transcript diagnostics recorded in `metadata.json` and included in assertion output for postmortem triage.【F:docs/work-notes/2025-10-24T06-30-00Z-boot-image-escalation-transcript-diagnostics.md†L1-L16】【F:tests/test_boot_image_vm.py†L360-L706】【F:tests/test_boot_image_vm.py†L1122-L1204】
   - 2025-10-26T21-06-03Z SSH retry exhaustion now captures `systemctl status sshd` and `journalctl -u sshd.service -b` alongside host stdout/stderr diagnostics, and the unit test asserts the new artifacts surface in metadata and assertion messages.【F:docs/work-notes/2025-10-26T21-06-03Z-boot-image-ssh-diagnostics.md†L1-L16】【F:tests/test_boot_image_vm.py†L1068-L1211】
   - 2025-10-27T02-30-00Z unexpected `pexpect` EOFs now trigger the same structured diagnostics as other harness failures and a unit test verifies login transcripts are recorded in metadata.【F:docs/work-notes/2025-10-27T02-30-00Z-boot-image-eof-diagnostics.md†L1-L17】【F:tests/test_boot_image_vm.py†L520-L611】【F:tests/test_boot_image_vm.py†L1225-L1303】
   - 2025-10-27T04-00-00Z abrupt QEMU exits now capture exit status diagnostics that are logged, catalogued in `metadata.json`, and asserted by the EOF regression test.【F:docs/work-notes/2025-10-27T04-00-00Z-boot-image-qemu-exit-diagnostics.md†L1-L14】【F:tests/test_boot_image_vm.py†L417-L470】【F:tests/test_boot_image_vm.py†L1373-L1439】
   - 2025-10-27T13-04-29Z storage and IPv4 timeouts now record `systemctl list-jobs` outputs alongside existing diagnostics so metadata and failure messages surface the active job queue.【F:docs/work-notes/2025-10-27T13-04-29Z-boot-image-systemd-jobs-diagnostics.md†L1-L14】【F:tests/test_boot_image_vm.py†L1051-L1183】
   - 2025-10-27T13-39-46Z IPv4 timeouts additionally capture `systemctl status systemd-networkd` and its journal so diagnostics catalogue the service state when DHCP waits fail.【F:docs/work-notes/2025-10-27T13-39-46Z-boot-image-networkd-diagnostics.md†L1-L13】【F:tests/test_boot_image_vm.py†L1148-L1187】【F:tests/test_boot_image_vm.py†L2044-L2193】
   - 2025-10-27T23-08-26Z IPv4 timeouts now snapshot `ip addr show dev <iface>` and `ip route show dev <iface>` outputs so diagnostics catalogue link configuration alongside systemd state.【F:docs/work-notes/2025-10-27T23-08-26Z-boot-image-ip-diagnostics.md†L1-L18】【F:tests/test_boot_image_vm.py†L1136-L1188】【F:tests/test_boot_image_vm.py†L2044-L2209】
   - 2025-10-28T01-15-00Z metadata capture now records the QEMU version and `_raise_with_transcript` includes it in failure messages, ensuring provenance for host-specific regressions.【F:docs/work-notes/2025-10-28T01-15-00Z-boot-image-qemu-version-diagnostics.md†L1-L17】【F:tests/test_boot_image_vm.py†L240-L305】【F:tests/test_boot_image_vm.py†L1405-L1459】【F:tests/test_boot_image_metadata.py†L24-L56】
   - 2025-10-28T12-44-37Z IPv4 timeouts now capture `ip -s link show dev <iface>` output so link statistics accompany address and routing diagnostics in both metadata and assertion messages.【F:docs/work-notes/2025-10-28T12-44-37Z-boot-image-ip-link-diagnostics.md†L1-L15】【F:tests/test_boot_image_vm.py†L1161-L1199】【F:tests/test_boot_image_vm.py†L2184-L2251】
   - 2025-10-29T19-20-22Z storage and IPv4 timeouts now snapshot `systemctl list-units --failed --no-legend` alongside job queues so metadata and failure messages surface failed services during triage.【F:docs/work-notes/2025-10-29T19-20-22Z-boot-image-failed-units-diagnostics.md†L1-L18】【F:tests/test_boot_image_vm.py†L1096-L1249】【F:tests/test_boot_image_vm.py†L1969-L2251】
   - 2025-10-29T19-55-52Z unit inactivity timeouts now snapshot `systemctl list-units --failed --no-legend` alongside job queues so metadata and failure messages surface failed services when waiting for units to stop.【F:docs/work-notes/2025-10-29T19-55-52Z-boot-image-unit-inactive-diagnostics.md†L1-L15】【F:tests/test_boot_image_vm.py†L1278-L1389】【F:tests/test_boot_image_vm.py†L2252-L2359】
   - 2025-10-29T20-25-29Z storage, IPv4, and unit inactivity timeouts now capture the kernel ring buffer via `dmesg`, logging and cataloguing the artifacts alongside existing diagnostics.【F:docs/work-notes/2025-10-29T20-25-29Z-boot-image-dmesg-diagnostics.md†L1-L9】【F:tests/test_boot_image_vm.py†L1137-L1389】【F:tests/test_boot_image_vm.py†L2102-L2567】
   - 2025-10-29T20-45-20Z storage timeouts archive `/run/pre-nixos/storage-status` snapshots as labelled diagnostics and surface the contents in failure messages for faster triage.【F:docs/work-notes/2025-10-29T20-45-20Z-boot-image-storage-status-diagnostics.md†L1-L16】【F:tests/test_boot_image_vm.py†L1080-L1159】【F:tests/test_boot_image_vm.py†L2036-L2177】
  - 2025-10-27T04-21-49Z BootImageVM failure metadata now lists the disk image and shell-quoted QEMU command so provenance survives outside `metadata.json`, with regression coverage guarding the new lines.【F:docs/work-notes/2025-10-27T04-21-49Z-boot-image-qemu-command-diagnostics.md†L1-L18】【F:tests/test_boot_image_vm.py†L368-L428】【F:tests/test_boot_image_vm.py†L1870-L1914】【F:tests/test_boot_image_vm.py†L1512-L1538】
   - 2025-10-09T15-30-00Z improvements laid the groundwork; continue iterating as new edge cases appear. 【F:docs/work-notes/2025-10-09T15-30-00Z-boot-image-vm-test-attempt.md†L1-L42】
   - 2025-10-24T03-00-00Z updates capture serial tails and systemd diagnostics in the harness log when timeouts occur. 【F:docs/work-notes/2025-10-24T03-00-00Z-boot-image-vm-diagnostics.md†L1-L17】【F:tests/test_boot_image_vm.py†L286-L341】【F:tests/test_boot_image_vm.py†L599-L675】

2. **Rebuild the boot image with future network/storage tweaks and rerun the VM regression.**
   - Use the now-working dev shell workflow to produce new ISOs whenever changes land, then run `pytest tests/test_boot_image_vm.py -vv` without interruption to validate end-to-end behaviour.
   - Promote passing serial/journal logs to `docs/boot-logs/` with updated test reports.
   - 2025-10-29T21-32-03Z - Rebuilt the ISO and reran the full regression suite; see `docs/work-notes/2025-10-29T21-32-03Z-boot-image-vm-regression.md` and `docs/test-reports/2025-10-29T21-32-03Z-boot-image-vm-test.md` for command output and results.【F:docs/work-notes/2025-10-29T21-32-03Z-boot-image-vm-regression.md†L1-L7】【F:docs/test-reports/2025-10-29T21-32-03Z-boot-image-vm-test.md†L1-L15】

3. **Capture follow-up boot timings after configuration adjustments.**
    - With the harness stable, collect new timing data after each substantive change to detect regressions early.
    - 2026-04-25T19-35-35Z - Root-cause review replaced the broad early-DHCP approach with a targeted networkd refresh fast-path (`networkctl reload` + `networkctl reconfigure lan`) and retained restart fallback; next VM timing pass should measure improvement without overriding static/rename workflows. See `docs/work-notes/2026-04-25T19-35-35Z-network-init-delay-root-cause.md`.

4. **Ensure the full test suite runs without skips.**
    - Audit pytest skips and prerequisites so the VM suite remains active, and maintain CI coverage for the entire suite.
    - 2026-10-18T02-53-00Z - In a Claude Code cloud session the full suite ran with no skips: `236 passed` in 17m14s, VM tests included, under TCG. See `notes/2026-10-18T025300Z-vm-run.md`. CI coverage is still outstanding.

5. **Add unit coverage for the TUI plan editor.**
   - Drive `pre_nixos.tui._edit_plan` via a fake window with scripted inputs for arrays and LVs, including invalid input handling.
   - 2026-04-25T17-43-55Z - Added a regression that verifies LV edits in `_edit_plan` also refresh the derived `plan["disko"]` structure used by `apply`, preventing stale LV sizes from being provisioned.

9. **Plan AArch64 support (Raspberry Pi CM4 microSD boot image).** *(user request, 2026-10-18T04-35-00Z)*
   - Goal: build an AArch64 boot image that can be written to a microSD card to boot e.g. a CM4. Use the stock NixOS AArch64 SD image as the base; it works, including on the serial console.
   - Deliverable: a top-down plan from requirements, with a design debate for each choice and a list of unknowns, each with an experiment to resolve it. Start after the race-fix PR.
   - 2026-10-18T14-21-35Z - Plan written: `plans/2026-10-18T142135Z-aarch64-cm4-boot-image-plan.md`.
     - E1 (module evaluates on the stock SD image), E2 (this host builds AArch64 via binfmt) and E3 (only 44 derivations built locally) are done.
     - Found a safety gap: the SD boot card is not excluded from storage plans (§3.1).
     - Its §3.1 (boot-medium protection) is now done via #306, #308 and #309.
   - 2026-10-18T22-03-51Z - User answers received and recorded (plan §8; verbatim copy `plans/2026-10-18T220351Z-aarch64-user-answers.txt`).
     - Requirements §2 approved and applied to `automated-pre-nixos-reqs.md` (R-IDs).
     - Install target: NVMe. Refusing to install on a wrong `BOOT_ORDER` is acceptable.
     - **Next:** implement work items 3 to 9 of the plan in order (not started).
   - 2026-10-19:
     - Items 3 to 8 are done and merged in trbarbour/NixOS-boot-image#315 (0.18.1, 2026-10-20 03:08Z).
     - 2026-10-20/21:
       - E9b to E9b-4 on the CM4 (#316, closed): U-Boot moved to v2026.10, plus a local patch for NVMe read/write DMA translation, which is verified on hardware.
       - Item 9 (the `BOOT_ORDER` check, 0.19.0) is done.
       - VM tests at 0.19.1: the full regression had 11 passed and 1 stale test, which was fixed. The AArch64 module then passed 4/4.
     - **Next:** item 10, hardware acceptance on the CM4 (the user).
       - 2026-10-21: the first attempt used an image built without a root key, so `end0` was not renamed and SSH failed. That is designed behaviour: `configure_lan` skips when no key is embedded (user confirmed). The user's NVMe holds a Windows GPT, so auto-provisioning will not run (reqs §2.3) unless the user wipes it.
       - 2026-10-22: attempt 1 with 0.20.0 and a site key (`docs/test-reports/2026-10-22T025029Z-cm4-item10-acceptance-1.md`).
         - Worked: LAN renamed with DHCP, the BOOT_ORDER check passed, disko provisioned the NVMe.
         - Failed: `nixos-install` stopped on a duplicate `boot.loader.grub.enable` (#320).
         - Fixed in 0.20.1: the Pi loader is now a separate module with `mkForce`, tested against real `nixos-generate-config` output.
         - **Next:** the user rebuilds from 0.20.1, wipes the NVMe, and repeats the test.
       - 2026-10-22: attempt 2 with 0.21.0 (`docs/test-reports/2026-10-22T154500Z-cm4-item10-acceptance-2.md`).
         - Worked: the install, then firmware → U-Boot 2026.10 → extlinux from NVMe, as far as `Starting kernel ...`.
         - Failed:
           - the installed initrd lacks `pcie-brcmstb`, so the system hung with no serial output and no DHCP (#323);
           - the installer's sshd waited for the whole auto-install (#324).
         - Both fixed in 0.21.1.
         - **Next:** the user rebuilds 0.21.1, wipes the NVMe, and retests. Open question: make serial the installed Pi's primary console?
       - 2026-10-23 (user decision): the primary console is a site setting (`primaryConsole`), serial by default on AArch64 and display on x86. It applies to the image and is inherited by the installed system. Implemented in 0.22.0 (`plans/2026-10-23T022949Z-primary-console-design.md`).
       - 2026-10-23: attempt 3 with 0.22.0 (`docs/test-reports/2026-10-23T142031Z-cm4-item10-acceptance-3.md`).
         - The installed system boots from NVMe with serial login and SSH. #323 and #324 are confirmed on hardware, and serial primary works.
         - Failed: `lan` holds two DHCP leases, because NetworkManager runs beside networkd (#326). Also, each broadcast appears twice on serial (#327).
         - Both fixed in 0.22.1.
         - **Next:** the user rebuilds 0.22.1 and retests. Expected: one lease, single broadcasts.

10. **Stop old boot-image builds from filling the disk.** *(anomaly, 2026-10-18T22-31-37Z)*
    - The first 26.05 VM regression failed before any test ran. The ISO build stopped in xorriso with `Image size 716672s exceeds free space on media 441800s`, because the session's disk allowance was spent.
    - Cause: 15 unrooted 25.05 ISOs at 1.4 GiB each were left in `/nix/store` by earlier builds. Deleting them freed 20.1 GiB.
    - Plan: a helper that deletes boot-image store paths other than the current one, called from the VM fixture's build step (or the session hook) when free space is low. Record the disk headroom in the run metadata so this shows up early.
    - 2026-10-19 - It happened again, and the full VM regression's output was lost (ENOSPC, also in `/tmp`). A second cause: pytest kept the tmp dirs of the **last 3 sessions**, each holding the VM disk images (now including 14 GiB of RAID disks, about 5 GiB of it written by the RAID-1 resync).
      - Mitigation (0.12.1): `tmp_path_retention_count = 1` in `pytest.ini`. Verified by experiment: three consecutive runs left only the latest dir.
      - 2026-10-19 (0.17.1) - It happened again twice: the AArch64 image build hit `zstd … No space left on device`, and the x86 regression's RAID and USB tests failed with ENOSPC.
        - Root cause: **every VM fixture was session-scoped**, so all VMs and their disk images lived until the end of the run (primary, hot-plug, residue, 14 GiB of RAID disks, USB stick and target, the AArch64 card), on top of a 21 GiB store.
        - Fix: VM and disk fixtures are now module-scoped (each is used by exactly one test file) and delete their images at teardown. The image builds stay session-scoped.
        - Disk headroom is now logged in `harness.log` at VM start and at teardown.
        - `nix-collect-garbage` freed 18.0 GiB this time.
        - Pitfall: `pgrep -f "pytest -m vm"` matches its own command line; use `pgrep -f "[p]ytest -m vm"`.
      - Still to do: the stale-ISO helper above.

30. **`uptime` reports about 220 days on the installer and on the first boot of the installed system; `date -u` is right.** *(anomaly, 2026-10-24, user)*
    - 220 days is the time from systemd's built-in clock epoch (2026-03-17, seen in attempt 1) to now.
    - coreutils 9.11's `uptime` computes now minus a boot time taken from the utmp `BOOT_TIME` entry. Without that entry, it falls back to the mtime of `/var/lib/systemd/random-seed` (gnulib `boot-time-aux.h`); only after that does it use the kernel's counter.
    - **Hypothesis:** both are written early in boot, before NTP corrects the clock. On a first boot (the installer always; a fresh install, which has no `/var/lib/systemd/timesync/clock`), the clock still holds the epoch at that moment. A later boot restores the clock saved at shutdown, so the error should be small.
    - **2026-10-24, confirmed (user): `who -b` shows 2026-03-17 and `/proc/uptime` is right.** So the utmp boot record was written before the clock was corrected.
    - To confirm, on the CM4:
      - `cat /proc/uptime` should be right;
      - `who -b` should show 2026-03-17;
      - `stat -c %y /var/lib/systemd/random-seed` should show its mtime;
      - after a reboot, `uptime` should be about right.
    - Not caused by pre-nixos; it comes from the board having no RTC (item 23's board). To decide: document it, or keep it out of pre-nixos's own logs.

34. **An old SATA SSD is planned as an HDD.** *(user report, 2026-11-06, the first BIOS PC: 128 GB SATA SSD `sda` plus two 750 GB HDDs, serial ISO 0.25.0)*
    - The plan put `main` on a RAID-1 of the HDDs and `sda` in `large`; the TUI showed `sda` as an HDD.
    - pre-nixos uses only the kernel's `/sys/block/<disk>/queue/rotational` (`inventory.py:52`).
    - **Hypothesis:** the kernel reports `1` because the drive's ATA identify data does not report "solid state" (word 217), as some early SSDs do not.
    - Asked the user for `queue/rotational`, `lsblk ROTA` and `hdparm -I` (rotation rate).
    - Then design an override (a site setting, a TUI toggle, or reading the rotation rate).
    - **2026-11-06, confirmed (user):**
      - `/sys/block/sda/queue/rotational` = 1;
      - `lsblk`: `sda 1 sata G.SKILL 128GB SSD`;
      - `hdparm -I /dev/sda | grep -i rotation` prints nothing, so the drive does not report a rotation rate and the kernel defaults to rotational.
      - Not a pre-nixos defect. The user can lay the disks out in the TUI.
      - Optional improvement (user to decide): an override, such as a site setting listing disks to treat as SSD, a TUI toggle, or treating a model name containing "SSD" as solid-state.
    - **2026-11-06, user decision:** do both of these (not many such drives are expected):
      1. When an apparently rotational disk has "SSD" in its model name, do not assume: **ask**, and block auto-install until answered.
      2. A per-disk SSD/HDD toggle in the TUI.
      - Needs a short design (where the question is asked; how auto-install reports the block).
    - **2026-11-07: design** `plans/2026-11-07T161535Z-ssd-model-name-design.md`. Finding F3: on blank disks the boot run provisions storage even without auto-install, so the design recommends blocking provisioning too (D2 (b)). Waiting on the user: R-S3/R-S4, D2.
    - **2026-11-07 (user):** R-S3/R-S4 approved; D2 (b) (block provisioning and auto-install).
    - **Implemented in 0.26.0:**
      - `disk_class.py` (the D1 rule, answers applied to the inventory, the plan's `disk_classes`);
      - `pre-nixos --ssd/--hdd`; a run that would provision or install stops first (exit 3, `REASON=disk-class-unconfirmed`);
      - the boot service reports exit 3 as `STATE=plan-only`, `DETAIL=disk-class-unconfirmed` (flake check `boot-service-status`), and the login notice says how to answer;
      - TUI: a question per unconfirmed disk at start, and `T` to switch any disk's class.
      - U1 resolved by experiment: `notes/2026-11-07T165520Z-u1-scsi-unreported-rotation.md`. VM test `tests/vm/test_disk_class_vm.py`.
      - **2026-11-08, user:** with 0.26.0, `pre-nixos --plan-only` on the PC did not ask; the SSD was still planned as an HDD. **Root cause (#336, experiment `notes/2026-11-08T003000Z-u2-sata-model-truncation.md`):** for SATA disks, sysfs `device/model` is 16 characters (`G.SKILL 128GB SS`). The VM stand-in was virtio-scsi, which does not truncate. **Fix in 0.26.1:** the model comes from `device/vpd_pg89` (ATA IDENTIFY) when present; the VM test now uses an AHCI disk with the user's model name.
      - 2026-11-08: the SATA VM test **passed** (guest sysfs model `G.SKILL 128GB SS`; journal names `G.SKILL 128GB SSD`). The user's real drive page (serial blanked) is a fixture and decodes to the full model; its rotation rate (word 217) is 0.
      - 2026-11-08: RAID VM test passed with the SATA-capable disk helper; `nix flake check` passed (inputs over git, `scripts/nix_git_inputs.py`).
      - 2026-11-07, VM runs: run 1 failed on the test's own `cat /proc/mdstat` (no md driver when nothing is provisioned); run 2 found the TEST SSD named `sdb`, which exposed #334 (sd names follow probe order). Run 3 **passed** (`notes/2026-11-07T172113Z-vm-run`). `test_raid_provisioning.py`, fixed for #334, **passed** (`notes/2026-11-07T172610Z-vm-run`). `nix flake check` passed, including the new `boot-service-status`.

## Closed 2026-11-12: item 11 (fixed in 0.32.3)

11. **Planner gives a 4 MiB swap LV on two SSDs.** *(anomaly, 2026-10-19)*
    - `plan_storage("fast", [vda 4G, vdb 4G], ram_gb=2)` plans `md0` RAID-0, `slash` 6136M and `swap` **4M** in `main`.
    - Reqs §2.4: swap goes in `main` "when no rotating tier exists and capacity allows"; "if there is insufficient capacity anywhere, swap may be omitted". A 4 MiB swap is neither a real size nor omitted, so it looks like `slash` is sized before swap.
    - Similarly, SSD + 3 HDD gives `data` 4M on `large`.
    - To do: reproduce in a unit test, then root-cause against §2.4.
    - Related (2026-10-19, AArch64 E5 run5): a solid-state device too small for `slash` still becomes `main`. The planner postcondition (#313) then stops pre-nixos, which is safe but leaves no plan at all. Seen with QEMU virt's 128M flash (`mtdblock0`); that device is now excluded as a non-candidate. Design question: choose `main` only where `slash` fits.
    - **2026-11-12, audit:** still reproduces for two 4 GiB SSDs with 2 GiB RAM: `main` gets `slash` 6136M and `swap` **4M**. The SSD + 3 HDD case is fixed (`data` is now 6136M on `large`).

## Closed 2026-11-12: item 54 (user decision: keep `slash` first)

54. **Small disks: `slash` takes everything before swap and `home`.** *(design question, 2026-11-12T02-47Z, found while fixing item 11)*
    - `slash` is planned first, at up to 50 GiB, so a `main` smaller than about 52 GiB has no `home`, and, when swap falls back to `main` (no rotating disks), no swap. Example: one 20 GiB SSD with 16 GiB RAM gives `slash` 19448M and nothing else.
    - Before 0.32.3 these were 4 MiB slivers (item 11), so nothing usable was lost; the question is only whether small systems should reserve room for swap or `home`.
    - For the user: keep `slash` first, or reserve some swap (e.g. up to RAM, or a fraction of `main`) before `slash` on small disks? Needs a short design debate; reqs §2.4 says swap goes in `main` "when capacity allows".

## Closed 2026-11-15: item 14 (fixed in 0.32.4)

14. **Test-only path in `install._is_mount_ready`.** *(anomaly, 2026-10-19)*
    - Under pytest, the function treats `ROOT/etc` existing as "mounted" (`PYTEST_CURRENT_TEST`). That is test logic in product code.
    - Replace it with an injected predicate, as `boot_platform.install_boot_files` does.
    - **2026-11-12, audit:** still open: `install.py` checks `PYTEST_CURRENT_TEST` in two places (lines 241 and 1060).

## Closed 2026-11-15: item 29 (fixed in 0.32.5)

29. **The installed system shows its LAN announcement twice.** *(anomaly, 2026-10-23; second source in #327)*
    - `pre-nixos-auto-install-ip` has `StandardOutput = "journal+console"`, and `announce-lan-ip.sh` also writes to `/dev/console`, because `pre-nixos-console` is absent on the installed system.
    - Reproduce, then decide on one path to the console, e.g. `StandardOutput = "journal"`.
    - **2026-11-12, audit:** still open: `pre-nixos-auto-install-ip` still has `StandardOutput = "journal+console"` (`pre_nixos/templates/auto-install-ip.nix`).

## Closed 2026-11-15: item 21 (fixed in 0.32.6)

21. **Duplicate "Starting automatic NixOS installation" line after a failure.** *(anomaly, 2026-10-22)*
    - The journal shows it again after `Auto-install failed: nixos-install`, at the same second, apparently a buffered message replayed. Reproduce in a unit test, then root-cause.

## Closed 2026-11-15: item 55 (user decision: keep both announcements)

55. **The installer announces its LAN address twice, at two moments.** *(question for the user, 2026-11-15T04-20Z, found in item 29's VM run)*
    - `network.configure_lan` announces as soon as `lan` gets an address (early: the user can SSH in during a long provisioning). The boot service script's `announce_network` announces again when the run ends (`notes/2026-11-15T041538Z-vm-run/logs/serial.log`, lines 81 and 152).
    - Each reaches each console once (item 29 holds); they are two events by design, predating item 29.
    - For the user: keep both (the end-of-run one confirms the address after provisioning, and covers a link that came up late), or announce once?

## Closed 2026-11-15: item 8 (fixed in 0.32.7)

8. **Let `collect_pre_nixos_journal.py` capture the whole run.**
   - 2026-10-18T04-04-07Z - The script collects the journal right after login, while `pre-nixos` is still running, so it captured only 2 lines. This behaviour predates the 0.9.3 repair. Wait for the unit to go inactive first, as the VM tests do.
    - **2026-11-12, audit:** still open: `scripts/collect_pre_nixos_journal.py` does not wait for the unit to finish.

## Closed 2026-11-15: item 6 (fixed in 0.32.8)

6. **Narrow the flake's package source (`src = ./.`).**
   - 2026-10-19 evidence that this matters:
     - Committing four new test files during a VM run changed the `pre-nixos` source, and so the whole AArch64 system.
     - The image and a second evaluation of the system disagreed (`q9m06…` vs `cbcs15…`). The fixture's precondition caught it.
     - Test-only edits should not change the product image. Rule until fixed: do not commit or edit tracked files while a VM run is evaluating.
   - 2026-10-18T03-05-00Z - Every tracked-file change, docs included, alters the boot-image derivation. Shown: commit `4bb90dd` → `rmhwpzbb…`, current HEAD → `s8l0sbw4…`, with identical inputs. This defeats build caching and makes it harder to show two ISOs are the same. Consider `lib.fileset` restricted to `pre_nixos/`, `modules/` and packaging files; needs a design debate.
    - **2026-11-12, audit:** still open: the package's `src = ./.` (flake.nix line 93).

## Closed 2026-11-15: item 19 (fixed in 0.32.8)

19. **Move the VM fixtures and scripts from PRE_NIXOS_ROOT_KEY/--impure to sites.** *(follow-up, site-settings design D2)*
    - `tests/vm/fixtures.py`, `scripts/manual_vm_debug.py` and `scripts/collect_sshd_pre_nixos_debug.py` still pass the key through the legacy environment fallback.
    - Move them to `--override-input site path:<tmp dir>`, then decide whether to drop the fallback.
    - **2026-11-12, audit:** still open: `tests/vm/fixtures.py`, `scripts/manual_vm_debug.py` and `scripts/collect_sshd_pre_nixos_debug.py` still use `PRE_NIXOS_ROOT_KEY`.

## Closed 2026-11-16: item 56 (user decisions)

56. **Questions left by items 6 and 19.** *(for the user, 2026-11-15T14-01Z)*
    - **The ISO name carries the git revision** (`pre-nixos-<version>-g<rev>[-dirty]-…`), so any commit, docs included, renames the image and changes its derivation, even with item 6's narrow package source. This looks deliberate (provenance). Keep it, or keep the revision only in the image's metadata (e.g. `/etc/pre-nixos-version`) so that two images built from the same code are byte-identical?
    - **The legacy `PRE_NIXOS_ROOT_KEY`/`PRE_NIXOS_AUTO_INSTALL` fallback** (`flake.nix`, `nix/site.nix`, under `--impure`; site-settings design D2c) has no remaining user in this repository after item 19. Keep it for people's own scripts, or drop it?

## Closed 2026-11-16: item 7 (fixed in 0.32.9)

7. **Make the VM harness (`tests/vm/`) type-check cleanly.**
   - 2026-10-18T03-25-00Z - `mypy --check-untyped-defs` reports 18 errors in `tests/vm/{controller,fixtures,metadata}.py`. Reviewed: none is a known runtime bug.
     - 4× "Missing return": the functions end in `_raise_with_transcript`, which always raises but is annotated `-> None`; annotate it `NoReturn`.
     - 3× undefined `Dict`: annotations only, under `from __future__ import annotations`.
     - 4× undefined `pexpect`: a `TYPE_CHECKING` import alias.
     - The rest are generator-fixture return types and `object`-typed metadata dicts.
   - Then add a mypy check over `scripts/` and `tests/vm/` to the suite, so drift between script and harness APIs is caught at check time rather than at run time.
    - **2026-11-12, audit:** still open: `[tool.mypy] files` lists no `tests/vm/` or `scripts/` modules.

## Closed 2026-11-23: item 57 (fixed in 0.33.0)

57. **Drop the legacy `PRE_NIXOS_ROOT_KEY`/`PRE_NIXOS_AUTO_INSTALL` fallback.** *(user decision on item 56, 2026-11-16)*
   - The site (`--override-input site path:<dir>`) is the only way in; nothing in this repository uses the environment fallback since item 19.
   - Remove it from `flake.nix` and `nix/site.nix` (site-settings design D2c), with `--impure` from the docs; then `tests/vm/site_build.build_environment` need not clear it. Test first: a flake check that an exported `PRE_NIXOS_ROOT_KEY` no longer reaches the image.

## Closed 2026-11-24: item 58 (fixed in 0.33.1)

58. **`nix flake check --no-build` cannot evaluate `packages.x86_64-linux.default`.** *(anomaly, 2026-11-23, found during item 57)*
   - It stops with `error: path '…-pre-nixos-root-key.pub' is not valid` on `main` (0ab999d), and with `…-pre-nixos-boot.nix` on item 57's branch. Evaluating the image reads store paths that `--no-build` will not realise.
   - CI runs the full `nix flake check`, so CI is unaffected; evaluating each check's `drvPath` works (26/26).
   - To do: find the reads (likely `system.extraDependencies` or the embedded key), and decide whether a cheap evaluation-only check is worth having.

## Closed 2026-12-02: item 59 (fixed in 0.33.2, #364)

59. **CM4: the SD installer fails at Switch Root, into an unusable emergency mode.** *(fault, 2026-12-02, user; trbarbour/NixOS-boot-image#364)*
   - Serial log: `docs/test-reports/2026-12-02T022312Z-cm4-sd-installer-switch-root-failed-serial.txt`. Stage 1 mounts the SD root and finishes NixOS Activation, then `Failed to start Switch Root`; root is locked in the initrd, so the reason is not visible.
   - Last AArch64 passes: VM 4/4 at 0.22.0 (2026-10-23), CM4 acceptance at 0.22.1 (2026-10-24). Everything since (nixpkgs 26.05.20261031, kernel 6.18.60; 0.23.0–0.33.1) was tested on x86 only.
   - 2026-12-02T02:23Z: `tests/vm/test_aarch64_boot.py` started on main (71983ed) to reproduce.
   - Asked the user: the image's version and how the card was written; whether the installer's initrd emergency shell should be reachable.

## Closed 2026-12-02: item 60 (fixed in 0.34.0)

60. **Make the installers' initrd emergency shell reachable.** *(user decision, 2026-12-02, during item 59 / #364)*
   - On the CM4 the stage-1 failure ended in "Cannot open access to console, the root account is locked", so its cause could not be read on the board.
   - User: "Yes, make the initrd emergency shell reachable." A site override was discussed; the user doubts it is worth it, since the installer's console login is passwordless anyway. Recommended: no override now; if an installer ever gets a console password, the initrd shell uses the same credential (`emergencyAccess` accepts a hash). **User, 2026-12-02: "OK, no override; go ahead with item 60 after the merge."**
   - Plan, test first: `boot.initrd.systemd.emergencyAccess = true` in the installer module (ISO and SD); a requirement in reqs §2.7; a flake check on both configurations; an AArch64 VM test booting with `rd.systemd.unit=emergency.target` that expects a root shell on serial.

## Closed 2026-12-02: item 18 (done in 0.34.1, #367)

18. **CI tiers 2 and 3, and the mypy ratchet.** *(user request, 2026-10-21; tier 1 is trbarbour/NixOS-boot-image#318)*
    - 2026-10-21: #318 merged; `pre_nixos/boot_order.py` added to `[tool.mypy] files` on #317's branch.
    - Tier 2: x86 VM tests (about 1 h), nightly or on a label.
    - Tier 3: AArch64 image and VM tests under emulation; needs a binary cache (e.g. Cachix) to fit a 6-hour job.
    - 2026-12-02 (after #364, which this would have caught): design `plans/2026-12-02T122632Z-ci-tiers-2-3-design.md`.
      - Probe run 46880929833: `ubuntu-24.04` has usable KVM; `ubuntu-24.04-arm` is native AArch64 without KVM; free for this public repo (billable 0 ms). So no binary cache is needed: tier 3 builds natively.
      - User: run on image-relevant PRs and weekly, the weekly run skipping a commit a weekly run already passed; blocking.
      - Built test first: `.github/workflows/vm.yml`, `scripts/vm_tier_gate.py`, the `aarch64` marker, `-accel kvm -accel tcg` in one `qemu_common_args` (also used by `test_installed_system_vm.py`); `tests/test_ci_vm_tiers.py`. R-Q2. 0.34.1.
      - Local x86 VM `test_pre_nixos_vm.py` through the new harness (no KVM here, so TCG by fallback): **3 passed** (`notes/2026-12-02T124016Z-vm-run`, 12:35–12:44Z).
      - First CI runs of the tiers (PR #367), each failure fixed test first:
        - SD card read-only for the runner user (`zstd -d` keeps the store mode);
        - `efi-virtio.rom` missing (`ipxe-qemu` is only recommended);
        - Codex: the AArch64 machine's named CPU model cannot run under KVM, so TCG only;
        - the HBA test stalled under KVM after the initrd loaded. H2 (a regression) was refuted locally under TCG (passes, 13:35–13:43Z); H1 (mptsas1068 + KVM) was confirmed by CI with that VM on TCG.
      - Green on 7945d46 (run 13:44–14:10Z): **tier 2: 16 passed, 25 min 13 s; tier 3: 5 passed, 12 min 43 s**; tier 1 about 3 min.

## Closed 2026-12-03: item 31 (left to post-install configuration; user decision)

31. **Use the Waveshare CM4-POE-UPS-BOX's battery-backed RTC.** *(user request, 2026-10-24; fixes item 30 at the source)*
    - **Facts (verified here):**
      - Kernel 6.18.56 sets the clock from `rtc0` when it registers, even for a module driver (`drivers/rtc/class.c:433–435`).
      - `CONFIG_RTC_HCTOSYS=y` and `CONFIG_RTC_SYSTOHC=y` (written back after NTP sync).
      - `rtc-pcf85063`, `i2c-bcm2835` and `i2c-mux-pinctrl` are modules.
      - Linux gets the **firmware's** device tree: U-Boot's `fdtdir` lookup fails ("Skipping fdtdir"), and the `blconfig` alias, which is only in the firmware's DT, is readable. So `config.txt` overlays apply.
      - **But the stock firmware set (`sd-image-aarch64.nix` `populateFirmwareCommands`, reused by `nix/rpi4-nvme-firmware.nix`) copies no `overlays/` directory, so `dtoverlay=` cannot work today.**
    - **Unverified:** the board's RTC chip and bus. Waveshare's CM4 PoE Board wiki (found by search; the UPS-BOX page was unreachable from here) says: PCF85063A on i2c-10, address 0x51, `dtparam=i2c_vc=on` and `dtoverlay=i2c-rtc,pcf85063a,i2c_csi_dsi`.
    - **Plan:**
      1. A manual experiment on the installed CM4: copy `i2c-rtc.dtbo` into `/boot/overlays/`, add the lines, reboot, check `/dev/rtc0`, set the RTC, reboot, and check that `who -b` is right.
      2. Then a design debate: ship `overlays/` in the firmware set, and how a site adds `config.txt` lines (a new site setting?), traced to this request.
    - **2026-11-12, audit:** item 30 (`uptime` wrong on a first boot) is folded in here; this item fixes it at the source.
    - 2026-12-02 (user): on **B3**, the first boot of a fresh 0.34.0 install, `uptime` shows "up 259 days", the epoch error of item 30 (2026-03-17 to now). The user will check whether the device tree supports the onboard RTC.
      - Suggested checks: `ls /dev/rtc*`; `dmesg | grep -i rtc`; `modprobe i2c-dev; ls /dev/i2c-*` (bus 10 needs `i2c_vc`); `i2cdetect -y 10` (PCF85063A at 0x51?).
      - Open question: is the RTC backed by its own cell, or by the UPS's 18650 cells (B3 has none)?
      - User, B3: `who -b` shows 2026-03-17 (item 30's cause confirmed on B3); **no `/dev/rtc`; no `i2c-10`**. The RTC's bus is not enabled in the firmware's device tree.
      - Next, a manual and reversible step on B3: append `dtparam=i2c_vc=on` to `/boot/config.txt` (a base-DT parameter, no `overlays/` needed); reboot; `modprobe i2c-dev; ls /dev/i2c-*`; `i2cdetect -y 10` (and `-y 0`). If 0x51 answers, add the `i2c-rtc` overlay as the next experiment.
      - **Result (user, B3, 2026-12-02), after `dtparam=i2c_vc=on` and a reboot:** `/dev/i2c-0`, `/dev/i2c-10`, `/dev/i2c-22` appear, and `i2cdetect -y 10` finds **0x51** (plus 0x0c, 0x2f, 0x43, not identified). **The PCF85063A at i2c-10/0x51 is verified on hardware** (`docs/test-reports/2026-12-02T143937Z-cm4-b3-rtc-i2cdetect.txt`).
      - Next, with no overlay: `modprobe rtc-pcf85063`; `echo pcf85063 0x51 > /sys/bus/i2c/devices/i2c-10/new_device`; then `/dev/rtc0`, `hwclock -r`, `hwclock -w --utc` from an NTP-synced clock. Then power B3 off for a few minutes (it has no UPS cells) and read again: does the RTC keep time without the cells?
      - User (2026-12-02): **the RTC has its own lithium backup cell.** The open question above is answered: it does not depend on the UPS cells.
      - **Result (user, B3; `docs/test-reports/2026-12-02T145720Z-cm4-b3-rtc-driver.txt`):**
        - `uptime` right on this second boot ("up 0:00"), as item 30 predicted.
        - The driver works: `rtc-pcf85063` plus `new_device` gives `/dev/rtc0` (plain `hwclock -r` fails because `/dev/rtc` is another device; `--rtc=/dev/rtc0` works).
        - At attach: `rtc rtc0: Power loss detected, invalid time` and `hctosys: unable to read the hardware clock`. The oscillator-stop flag was set: never set, most likely.
        - About 2 min later the RTC read the right time before any `hwclock -w`. **Hypothesis:** the kernel wrote it (`CONFIG_RTC_SYSTOHC=y`, NTP-synced clock); not tested.
        - Then `hwclock -w --utc` set it explicitly.
      - Next: power B3 off completely for a few minutes; boot; attach the driver as above. Expect no "Power loss detected" and `hwclock --rtc=/dev/rtc0 -r` within seconds of `date -u`. Then design how the image enables it (the overlay vs a boot-time `new_device`; `i2c_vc` in `config.txt`).
      - **Result (user, B3, 2026-12-02):** after a full power-off, the RTC kept time on its own cell, matching `date -u` to the second. **The hardware works; only its configuration is missing.** Next: the design (a design debate for the user), then implement test first.

## Closed 2026-12-04: item 61 (fixed in 0.34.2)

61. **The installed Pi gets the firmware's device tree by accident; make it intentional.** *(finding, 2026-12-03, user's suggestion during item 31)*
   - `boot.loader.generic-extlinux-compatible.useGenerationDeviceTree` defaults to `true` (nixpkgs fa13731, `generic-extlinux-compatible/default.nix:41`), so extlinux has an `FDTDIR` line. `pre_nixos/templates/boot-rpi4-uboot-extlinux.nix` does not set it.
   - On every boot U-Boot logs `Skipping fdtdir …-dtbs for failure retrieving dts` and falls back to the firmware's device tree, which carries `config.txt`'s `dtparam`/`dtoverlay` (seen in `docs/test-reports/2026-12-02T132658Z-cm4-0.34-install-serial.txt`, both boots).
   - If the lookup ever succeeded, Linux would get the bare kernel tree, silently losing `config.txt` settings (e.g. the RTC's `i2c_vc`).
   - Plan, test first: set it to `false` in the installed-Pi template (nixos-hardware's U-Boot mode does the same, `mkDefault false`). The flake check `installed-rpi-boot-loader` asserts it, and the rendered extlinux has no `FDTDIR`. The installer SD image stays stock (R-P2). Version patch.
