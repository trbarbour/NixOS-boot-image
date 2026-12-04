# Written by pre-nixos: how the installed Raspberry Pi 4 / CM4 boots
#   Pi firmware -> NVMe-capable U-Boot -> /boot/extlinux/extlinux.conf
#   -> kernel + initrd -> LVM root on NVMe
# (plans/2026-10-19T132321Z-aarch64-item8-installed-bootloader-design.md, D3).
#
# A module of its own, not lines in configuration.nix: nixos-generate-config
# also sets some of these there, and an attribute defined twice in one file is
# a parse error (trbarbour/NixOS-boot-image#320).  Across modules the
# definitions merge, and mkForce makes the image's declaration win over
# whichever loader nixos-generate-config guessed from the running system.
{ lib, ... }:
{
  boot.loader.grub.enable = lib.mkForce false;
  boot.loader.systemd-boot.enable = lib.mkForce false;
  boot.loader.generic-extlinux-compatible.enable = lib.mkForce true;

  # No FDTDIR line in extlinux.conf, so U-Boot keeps the device tree the Pi
  # firmware hands it, with config.txt's dtparam/dtoverlay applied (task queue
  # item 61).  Until now that held only because U-Boot's fdtdir lookup failed
  # on every boot ("Skipping fdtdir ... failure retrieving dts"); a working
  # lookup would silently drop the firmware's settings.  nixos-hardware's
  # Raspberry Pi U-Boot mode makes the same choice.
  boot.loader.generic-extlinux-compatible.useGenerationDeviceTree = false;

  # The root is behind the BCM2711's PCIe bridge, whose driver is a module
  # that nixos-generate-config cannot detect (it scans PCI devices, not the
  # platform bridge); the SD installer has it only via all-hardware.nix
  # (trbarbour/NixOS-boot-image#323).
  boot.initrd.availableKernelModules = [ "pcie-brcmstb" "nvme" ];
}
