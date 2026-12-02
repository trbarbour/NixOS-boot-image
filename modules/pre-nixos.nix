{ config, lib, pkgs, ... }:
let
  cfg = config.services.pre-nixos;
  # Site settings (nix/site.nix): set by the flake's mkBootConfiguration from
  # one resolved value, which also builds the package with the same key.
  autoInstallEnabled = cfg.autoInstall;
  autoInstallFlag = if cfg.autoInstall then "1" else "";
  rootKeyEmbedded = cfg.rootKey != null;
  autoInstallNotice =
    if autoInstallEnabled then
      "Automatic installation is enabled; pre-nixos will provision NixOS and reboot into the installed system when finished."
    else
      "Automatic installation is disabled; run pre-nixos to configure networking and start installation.";
  sshNotice =
    if rootKeyEmbedded then
      ''
      SSH access:
        - Use the matching private key for the embedded root SSH key to log in as root.
        - Add additional public keys to /root/.ssh/authorized_keys if needed.
      ''
    else
      ''
      SSH access:
        - No root SSH key is embedded in this image.
        - Set a root password with passwd or add your public key to /root/.ssh/authorized_keys before enabling remote logins.
      '';
  # ``pre-nixos`` only executes disk and network commands when PRE_NIXOS_EXEC is
  # set.  Propagate it to login shells for the TUI and to the systemd unit so the
  # boot-time invocation can configure networking.  ``disko`` relies on
  # ``nixpkgs`` being available on ``$NIX_PATH`` when executing the generated
  # configuration, so expose the evaluated nixpkgs path alongside the execution
  # flag.
  preNixosExecEnv = {
    PRE_NIXOS_EXEC = "1";
    PRE_NIXOS_NIXPKGS = "${pkgs.path}";
    PRE_NIXOS_STATE_DIR = "/run/pre-nixos";
  }
  // lib.optionalAttrs cfg.enable {
    PRE_NIXOS_VERSION = pkgs.pre-nixos.version;
  }
  // lib.optionalAttrs (autoInstallFlag != "") {
    PRE_NIXOS_AUTO_INSTALL = autoInstallFlag;
  }
  # How the installed system boots (AArch64 plan item 8, design D4; R-B1).
  // {
    PRE_NIXOS_INSTALLED_BOOT = cfg.installedBoot;
  }
  // lib.optionalAttrs (cfg.rpiFirmware != null) {
    PRE_NIXOS_RPI_FIRMWARE = "${cfg.rpiFirmware}";
  };
  preNixosServiceEnv = preNixosExecEnv // {
    NIX_PATH = "nixpkgs=${pkgs.path}";
    # stdout is the journal's pipe, which Python block-buffers: lines arrived
    # at exit, out of order with stderr (task queue item 21).
    PYTHONUNBUFFERED = "1";
  };
  preNixosLoginNotice = builtins.readFile ./pre-nixos/login-notice.sh;
  preNixosServiceScript = import ./pre-nixos/service-script.nix { inherit pkgs; };
in {
  options.services.pre-nixos.enable = lib.mkEnableOption "run pre-nixos planning tool";
  options.services.pre-nixos.rootKey = lib.mkOption {
    type = lib.types.nullOr lib.types.path;
    default = null;
    description = ''
      The root SSH public key embedded in the image (reqs §2.7).  Set it
      through a site (nix/site.nix), not here: the flake builds the pre-nixos
      package with the same key.
    '';
  };
  options.services.pre-nixos.autoInstall = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "Install NixOS automatically once storage and network are ready.";
  };
  options.services.pre-nixos.primaryConsole = lib.mkOption {
    type = lib.types.enum [ "serial" "display" ];
    default = "display";
    description = ''
      The image's primary console (/dev/console: systemd status, emergency
      shells), which the installed system keeps (reqs R-C2, R-C1).  "serial"
      appends serialConsole once more, since the kernel prefers a repeated
      console= (design plans/2026-10-23T022949Z-primary-console-design.md);
      "display" keeps the stock order, which ends with tty0.  The flake's
      image formats set it (serial for the SD image).
    '';
  };
  options.services.pre-nixos.serialConsole = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    example = "ttyS0,115200n8";
    description = ''
      The serial console made primary when primaryConsole is "serial": one of
      the image's own console= entries (without "console=").  The flake
      chooses it from the image's stock console list.
    '';
  };
  options.services.pre-nixos.installedBoot = lib.mkOption {
    type = lib.types.enum [ "nixos-default" "rpi4-uboot-extlinux" ];
    default = "nixos-default";
    description = ''
      How the installed system boots.  "nixos-default" leaves the loader to
      nixos-generate-config (the x86 ISO).  "rpi4-uboot-extlinux" puts the Pi
      firmware and an NVMe-capable U-Boot on the target's FAT /boot and enables
      generic-extlinux-compatible (Raspberry Pi 4 / CM4; AArch64 plan item 8).
    '';
  };
  options.services.pre-nixos.rpiFirmware = lib.mkOption {
    type = lib.types.nullOr lib.types.package;
    default = null;
    description = "Files copied to the target's /boot for rpi4-uboot-extlinux.";
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [ {
    assertions = [ {
      assertion = (cfg.installedBoot == "rpi4-uboot-extlinux") == (cfg.rpiFirmware != null);
      message = "services.pre-nixos.rpiFirmware is required by, and only used with, installedBoot = \"rpi4-uboot-extlinux\".";
    } ];
    environment.systemPackages = [
      pkgs.pre-nixos
      pkgs.disko
      pkgs.util-linux
      pkgs.minicom
      pkgs.nixos-install-tools
      pkgs.nix
    ];
    environment.sessionVariables = lib.mkMerge [
      preNixosExecEnv
      { NIX_PATH = lib.mkForce "nixpkgs=${pkgs.path}"; }
    ];
    environment.interactiveShellInit = preNixosLoginNotice;
    environment.etc."issue".text = lib.mkForce ''
      <<< Welcome to the pre-nixos auto-install boot image (${config.system.nixos.label}, \m) - \l >>>
      ${autoInstallNotice}
      (PRE_NIXOS_AUTO_INSTALL=${autoInstallFlag})
      The "nixos" and "root" accounts have empty passwords for console logins.

      ${sshNotice}

      Networking starts automatically; verify connectivity with ip addr or networkctl.

      Run "nixos-help" for the NixOS manual.
    '';
    systemd.network.enable = true;
    networking.useNetworkd = lib.mkForce true;
    networking.useDHCP = lib.mkForce false;
    networking.networkmanager.enable = lib.mkForce false;
    # The installer modules enable ZFS support; pools are out of scope (reqs
    # §7), so adopt the safer 26.11 default rather than forcing imports.
    boot.zfs.forceImportRoot = false;
    # disko builds its generated script at run time, offline.  The script uses
    # makeBinaryWrapper; until 25.05 the guest could build that hook with the
    # image's pkgs.stdenv, but since 26.05 the installer modules keep only
    # stdenvNoCC.  Ship the hook itself (its closure carries the C compiler it
    # needs).  Guarded by tests/vm/test_disko_offline_closure.py.
    system.extraDependencies = [ pkgs.makeBinaryWrapper ];
    systemd.services.pre-nixos = {
      description = "Pre-NixOS setup";
      wantedBy = [ "multi-user.target" ];
      serviceConfig.Type = "oneshot";
      environment = preNixosServiceEnv;
      path = with pkgs; [
        coreutils
        disko
        dosfstools
        e2fsprogs
        ethtool
        gptfdisk
        iproute2
        lvm2
        mdadm
        nix
        nixos-install-tools
        parted
        systemd
        util-linux
      ];
      script = preNixosServiceScript;
    };

    # Keep OpenSSH disabled until secure_ssh hardens the configuration.
    # ``wantedBy = []`` ensures no other units pull ``sshd`` in automatically,
    # so only ``secure_ssh`` queues the non-blocking restart once the config is safe.
    # No ordering after pre-nixos.service: that unit runs the whole
    # auto-install, so the queued start would wait for it (#324).
    # #344 (reqs R-S5): the boot image never starts an md array degraded on
    # its own.  mdadm's last-resort timer runs `mdadm --run` on an array still
    # missing members after 30 s, which marks them missing in the others'
    # superblocks for good, so a member that appears late (an HBA disk at 68 s
    # on the user's PC) is dropped from the installed system's array.  With
    # the units masked, an incomplete array stays inactive and untouched until
    # its members arrive or someone runs `mdadm --run`.  Masked in the initrd
    # too: the ISO's stage 1 can last longer than 30 s.  Guarded by the flake
    # check no-degraded-md-start and tests/vm/test_late_raid_member_vm.py.
    systemd.units."mdadm-last-resort@.timer".enable = false;
    systemd.units."mdadm-last-resort@.service".enable = false;
    boot.initrd.systemd.units."mdadm-last-resort@.timer".enable = false;
    boot.initrd.systemd.units."mdadm-last-resort@.service".enable = false;

    # Item 60 (reqs R-A4): the initrd's emergency shell is reachable on the
    # console, without a password, as the installer's stage-2 console login
    # is.  On the CM4 a stage-1 failure ended in "Cannot open access to
    # console, the root account is locked" (#364), with its cause unreadable.
    # The ISO already had it from nixpkgs' installation-CD profile; the SD
    # installer did not.  If an installer ever gets a console password, this
    # should take the same hash (emergencyAccess accepts one).  Guarded by the
    # flake check installer-initrd-emergency-access and
    # tests/vm/test_aarch64_initrd_emergency.py.
    boot.initrd.systemd.emergencyAccess = true;

    services.openssh.enable = true;
    systemd.services.sshd.wantedBy = lib.mkForce [ ];
    systemd.services.sshd.serviceConfig.ExecStart =
      lib.mkForce "${pkgs.openssh}/bin/sshd -D -e -f /etc/ssh/sshd_config";
  }
  # The ISO's boot chain and console settings.  On AArch64 the stock SD image's
  # boot chain and set of kernel consoles stay untouched (reqs §2.9 R-P2;
  # AArch64 plan §3.4), checked by the flake check stock-aarch64-boot-settings;
  # only their order follows primaryConsole (below).
  (lib.mkIf pkgs.stdenv.hostPlatform.isx86 {
    # Legacy-BIOS installs (R-B4) need BIOS GRUB (i386-pc); the ISO's store has
    # only the EFI one.  NixOS's GRUB module installs pkgs.grub2 (no ZFS
    # support on our layouts).  The reference installed systems carry the rest
    # of what an installed system needs (task queue item 43, #340).
    system.extraDependencies = [ pkgs.grub2 ]
      ++ import ./pre-nixos/reference-installed.nix { inherit pkgs lib; };
    # Item 48 (reqs R-S6): SAS/RAID controller drivers in the initrd, so
    # their disks appear before the real root starts (and before pre-nixos's
    # inventory).  Loaded only when udev finds the hardware.
    boot.initrd.availableKernelModules = import ./pre-nixos/initrd-storage-drivers.nix;
    boot.kernelParams = [ "console=ttyS0,115200n8" "console=tty0" ];
    boot.loader.grub.memtest86.enable = true;
    boot.loader.grub.extraConfig = ''
      serial --speed=115200 --unit=0 --word=8 --parity=no --stop=1
      terminal_input serial console
      terminal_output serial console
    '';
  })
  # R-C2: the chosen serial console becomes primary by appearing again last;
  # the kernel prefers a repeated console= (design F1/F2).
  (lib.mkIf (cfg.primaryConsole == "serial") {
    assertions = [ {
      assertion = cfg.serialConsole != null;
      message = "services.pre-nixos.primaryConsole = \"serial\" needs services.pre-nixos.serialConsole";
    } ];
    boot.kernelParams = lib.mkIf (cfg.serialConsole != null) (lib.mkAfter [ "console=${cfg.serialConsole}" ]);
  })
  ]);
}
