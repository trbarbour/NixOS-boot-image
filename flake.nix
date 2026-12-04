{
  description = "Pre-NixOS setup tool";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    flake-utils.url = "github:numtide/flake-utils";
    disko.url = "github:nix-community/disko";
    disko.inputs.nixpkgs.follows = "nixpkgs";
    # Site settings (root SSH public key, auto-install), kept outside git and
    # supplied purely: `--override-input site path:<dir>`.  The default is the
    # repo's empty site (nix/site.nix; design
    # plans/2026-10-21T135252Z-site-settings-pure-images-design.md).
    site = { url = "path:./nix/site-default"; flake = false; };
  };

  outputs = { self, nixpkgs, flake-utils, disko, site, ... }:
    let
      inherit (flake-utils.lib) eachDefaultSystem;
      lib = nixpkgs.lib;
      preNixosVersion = lib.strings.removeSuffix "\n" (builtins.readFile ./pre_nixos/VERSION);

      siteLib = import ./nix/site.nix { inherit lib; };

      # Image file names say which pre-nixos built them: the version and the
      # git commit ("-dirty" for uncommitted changes), then nixpkgs' label and
      # the system, e.g. pre-nixos-0.21.0-g4852185-26.05.20261015.26f4107-aarch64-linux.img.zst.
      # nixpkgs' default names only carry its own version, so two pre-nixos
      # images were indistinguishable once copied out of the store.
      # The source in image names (#332): "g" and the git commit, "-dirty" for
      # uncommitted changes.  With --override-input (the README's site build)
      # Nix gives `self` no revision at all, only lastModifiedDate and narHash,
      # so the commit's date and a short hash of the source tree identify it
      # instead.  A wrapper flake (lib.mkBootImage) keeps the commit.
      sourceIdOf = src:
        if src ? shortRev then "g${src.shortRev}"
        else if src ? dirtyShortRev then "g${src.dirtyShortRev}"
        else "${src.lastModifiedDate or "undated"}-s${builtins.substring 0 8 (builtins.hashString "sha256" src.narHash)}";
      sourceRev = sourceIdOf self;
      # A primary console other than the format's default (R-C2) is named after
      # the commit, e.g. pre-nixos-0.25.0-g1234abc-serial-…-x86_64-linux.iso, so the
      # variants can be told apart (user request, 2026-10-31).
      imageBaseName = { label, system, consoleTag }:
        "pre-nixos-${preNixosVersion}-${sourceRev}${lib.optionalString (consoleTag != null) "-${consoleTag}"}-${label}-${system}";
      # The removed legacy fallback (design D2c, task queue item 57): its
      # variables are visible only under --impure, and are refused if set.
      legacyEnv = {
        rootKey = builtins.getEnv "PRE_NIXOS_ROOT_KEY";
        autoInstall = builtins.getEnv "PRE_NIXOS_AUTO_INSTALL";
      };
      settingsFor = siteDir:
        assert siteLib.refuseLegacyEnv legacyEnv;
        siteLib.resolveSettings (siteLib.readSite siteDir);
      flakeSettings = settingsFor site.outPath;

      # RAID arrays get no write-intent bitmap (reqs §2.2).  disko has no option
      # for it, and since mdadm 4.4 omitting --bitmap makes mdadm ask, so the
      # `echo 'y'` disko pipes in would answer that question instead of
      # "Continue creating array?".  --replace-fail turns an upstream change of
      # this line into a build failure.
      diskoOverlay = final: _: {
        disko = disko.packages.${final.stdenv.hostPlatform.system}.disko.overrideAttrs (old: {
          postPatch = (old.postPatch or "") + ''
            substituteInPlace lib/types/mdadm.nix \
              --replace-fail "mdadm --create " "mdadm --create --bitmap=none "
          '';
        });
      };

      pkgsFor = system:
        import nixpkgs {
          inherit system;
          overlays = [ diskoOverlay ];
        };

      preNixosModule = import ./modules/pre-nixos.nix;
      requiredToolNames = [ "disko" "gptfdisk" "mdadm" "lvm2" "ethtool" "util-linux" "kmod" ];

      # The site's hash, accepted only if libxcrypt can use it (reqs R-A2):
      # site.nix checks the MCF shape at evaluation, this checks parameters and
      # digest length at build time (nix/check-crypt-hash.pl; Codex on #345).
      checkedRootHash = pkgs: hash:
        pkgs.runCommand "pre-nixos-root-hashed-password" { nativeBuildInputs = [ pkgs.perl ]; } ''
          perl ${./nix/check-crypt-hash.pl} ${pkgs.writeText "pre-nixos-root-hash-unchecked" hash} > $out
        '';

      makePreNixosPackage = { system, rootKey ? null, rootHashedPassword ? null }:
        let
          pkgs = pkgsFor system;
          requiredToolPackages = pkgs.lib.attrVals requiredToolNames pkgs;
          requiredToolBinPath = pkgs.lib.makeBinPath requiredToolPackages;
        in
        pkgs.python3Packages.buildPythonApplication {
          pname = "pre-nixos";
          version = preNixosVersion;
          # Item 6: only what the build reads, so edits elsewhere (docs, notes,
          # tests, other tools) do not change the package or the boot image.
          src = pkgs.lib.fileset.toSource {
            root = ./.;
            fileset = pkgs.lib.fileset.unions [ ./pyproject.toml ./pre_nixos ];
          };
          pyproject = true;
          nativeBuildInputs = with pkgs; [ makeWrapper python3Packages.setuptools python3Packages.wheel ];
          propagatedBuildInputs = requiredToolPackages;
          postPatch = pkgs.lib.optionalString (rootKey != null) ''
            cp ${rootKey} pre_nixos/root_key.pub
          '';
          postInstall = pkgs.lib.optionalString (rootKey != null) ''
            install -Dm0644 ${rootKey} "$out/${pkgs.python3.sitePackages}/pre_nixos/root_key.pub"
          '' + pkgs.lib.optionalString (rootHashedPassword != null) ''
            install -Dm0644 ${checkedRootHash pkgs rootHashedPassword} \
              "$out/${pkgs.python3.sitePackages}/pre_nixos/root_hashed_password"
          '';
          # The embedded key and hash, for the site-* flake checks.
          passthru.rootKey = rootKey;
          # The installed system's hashed root password (reqs R-A1; design
          # plans/2026-11-10T140423Z-root-password-design.md D3).
          passthru.rootHashedPassword = rootHashedPassword;
          postFixup = ''
            for prog in pre-nixos pre-nixos-detect-storage pre-nixos-tui; do
              wrapProgram "$out/bin/$prog" --prefix PATH : ${requiredToolBinPath}
            done
          '';
        };

      # One definition for every platform's boot image (reqs §2.9 R-P1;
      # AArch64 plan §3.2): the platform's stock NixOS image plus pre-nixos.
      # `settings` (nix/site.nix resolveSettings) is the one source of both the
      # key embedded in the package and the module's options, so the image's
      # login notice and its behaviour cannot disagree (design D4).
      mkPreInstaller = { system, imageModules, settings, console, consoleTag ? null }:
        let
          package = makePreNixosPackage { inherit system; inherit (settings) rootKey rootHashedPassword; };
        in
        nixpkgs.lib.nixosSystem {
          inherit system;
          modules = [
            ({ ... }: { nixpkgs.overlays = [ diskoOverlay (_: _: { pre-nixos = package; }) ]; })
            preNixosModule
          ] ++ imageModules ++ [
            ({ config, ... }: {
              services.pre-nixos.enable = true;
              services.pre-nixos.rootKey = settings.rootKey;
              services.pre-nixos.autoInstall = settings.autoInstall;
              # R-C2, chosen per format by mkBootConfigurationWith.
              services.pre-nixos.primaryConsole = console.primary;
              services.pre-nixos.serialConsole = console.serial;
              # The ISO and SD modules set image.baseName with normal priority.
              image.baseName = lib.mkForce (imageBaseName { inherit system consoleTag; label = config.system.nixos.label; });
            })
          ];
        };

      preInstallerSystem = "x86_64-linux";

      # The stock AArch64 SD image (Raspberry Pi 4 family, e.g. CM4), unchanged
      # apart from pre-nixos (R-P2): Hydra's sd_image job, i.e. the *installer*
      # variant (installation-device profile: root/nixos console logins without
      # a password, as on the x86 ISO).  The bare sd-image-aarch64.nix leaves
      # root locked (E5 run4, 2026-10-19).  Built on x86_64 under binfmt
      # emulation (R-T1; scripts/lib/aarch64_emulation.sh).
      aarch64System = "aarch64-linux";
      stockSdImageModules = [ "${nixpkgs}/nixos/modules/installer/sd-card/sd-image-aarch64-installer.nix" ];

      # sdImage.preBuildCommands: nix/sd-root-headroom.sh on the root
      # filesystem image ($root_fs), which it may replace with a grown copy.
      sdRootHeadroomCommands = buildPkgs: ''
        root_fs=$(PATH=${lib.makeBinPath [ buildPkgs.e2fsprogs buildPkgs.coreutils buildPkgs.gawk ]}:$PATH \
          ${buildPkgs.bash}/bin/bash ${./nix/sd-root-headroom.sh} "$root_fs")
      '';

      # Boot-image formats (design D5): the system each runs on, the stock
      # image modules, and the image attribute.
      formats = {
        iso = {
          system = preInstallerSystem;
          imageModules = [
            "${nixpkgs}/nixos/modules/installer/cd-dvd/iso-image.nix"
            "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix"
          ];
          image = config: config.system.build.isoImage;
          # R-C2.  The ISO lists one serial console, which is the one used.
          primaryConsole = "display";
          serialConsole = null;
        };
        sd = {
          system = aarch64System;
          imageModules = stockSdImageModules ++ [
            # The x86 ISO gets this from its CD modules; the SD modules set none.
            ({ lib, ... }: { system.stateVersion = lib.mkDefault lib.trivial.release; })
            # The installed system boots from NVMe via the Pi firmware and an
            # NVMe-capable U-Boot (AArch64 plan item 8; R-B1).
            ({ config, pkgs, ... }: {
              services.pre-nixos.installedBoot = "rpi4-uboot-extlinux";
              services.pre-nixos.rpiFirmware = pkgs.callPackage ./nix/rpi4-nvme-firmware.nix {
                inherit (config.sdImage) populateFirmwareCommands;
                ubootRpi4Nvme = pkgs.callPackage ./nix/uboot-rpi4-nvme.nix { };
              };
            })
            # #364 (task queue item 59): the stock root filesystem is shrunk to
            # its minimum, leaving its free inodes to chance (49 at 0.33.1), and
            # stage-1 activation and Switch Root failed before stage 2 grows
            # it.  Grow it at build time, and fail the build without headroom.
            ({ pkgs, ... }: {
              sdImage.preBuildCommands = sdRootHeadroomCommands pkgs.buildPackages;
            })
          ];
          image = config: config.system.build.sdImage;
          # R-C2.  The stock SD image lists two serial consoles, for different
          # boards (nixpkgs: ttyS0 "for Tegra", ttyAMA0 "for QEMU's -machine
          # virt"), and the kernel prefers only one; if it is absent,
          # /dev/console falls back to the display (design F6).  R-P1's Pi 4
          # family uses the mini UART, ttyS0: on the CM4 it carries the console,
          # and there is no ttyAMA0 (design §5).
          primaryConsole = "serial";
          serialConsole = "ttyS0,115200n8";
        };
      };

      # R-C2: the serial console to make primary, taken from the format's own
      # console list (design §5).  A format names one when the list has
      # several; a name outside the list is an error.
      consolesOf = params: map (lib.removePrefix "console=") (builtins.filter (lib.hasPrefix "console=") params);
      isSerialConsole = console: builtins.match "tty[0-9]+(,.*)?" console == null;
      serialConsoleFor = { format, consoles, named }:
        let serials = lib.unique (builtins.filter isSerialConsole consoles); in
        if named != null then
          (if builtins.elem named serials then named
           else throw "pre-nixos: format ${format} names serial console ${builtins.toJSON named}, which is not among its consoles ${builtins.toJSON serials}")
        else if builtins.length serials == 1 then builtins.head serials
        else throw "pre-nixos: format ${format} has serial consoles ${builtins.toJSON serials}; name one in formats.${format}.serialConsole";

      formatOf = format:
        formats.${format} or (throw "pre-nixos: unknown boot-image format ${builtins.toJSON format}; supported: ${lib.concatStringsSep ", " (builtins.attrNames formats)}");

      # A boot image's NixOS configuration from a format and a site directory
      # (default: the flake input `site`).  Exported as lib.mkBootConfiguration.
      # `primaryConsole` ("serial" | "display" | null), when given, overrides the
      # site's setting: the variant packages use it (R-C2).
      mkBootConfigurationWith = { format, settings, primaryConsole ? null }:
        let
          f = formatOf format;
          build = console: consoleTag:
            mkPreInstaller { inherit (f) system imageModules; inherit settings console consoleTag; };
          # The format's own consoles: the image with nothing appended.
          consoles = consolesOf (build { primary = "display"; serial = null; } null).config.boot.kernelParams;
          primary =
            if primaryConsole != null then primaryConsole
            else if settings.primaryConsole != null then settings.primaryConsole
            else f.primaryConsole;
        in
        assert lib.assertMsg (builtins.elem primary [ "serial" "display" ])
          "pre-nixos: primaryConsole must be \"serial\" or \"display\", not ${builtins.toJSON primary}";
        build {
          inherit primary;
          serial = serialConsoleFor { inherit format consoles; named = f.serialConsole; };
        } (if primary == f.primaryConsole then null else primary);
      mkBootConfiguration = { format, site ? null, primaryConsole ? null }:
        mkBootConfigurationWith {
          inherit format primaryConsole;
          settings = if site == null then flakeSettings else settingsFor site;
        };

      # Flake checks for the site settings (design §2).  They pass an empty
      # environment explicitly, so they are deterministic even under --impure.
      noEnv = { rootKey = ""; autoInstall = ""; };
      # Resolved settings with nothing set, as the default site gives.
      noSettings = { rootKey = null; autoInstall = false; primaryConsole = null; rootHashedPassword = null; };
      fixtureSite = ./tests/fixtures/site-example;
      otherKey = ./tests/fixtures/other_root_key.pub;
      fails = value: !(builtins.tryEval (builtins.deepSeq value value)).success;
      siteChecks = {
        # A site's key and auto-install reach both images, package and module alike.
        site-settings =
          let
            want = builtins.readFile (fixtureSite + "/root_key.pub");
            settings = siteLib.resolveSettings (siteLib.readSite fixtureSite);
            ok = format:
              let c = mkBootConfigurationWith { inherit format settings; }; in
              c.pkgs.pre-nixos.rootHashedPassword == (import (fixtureSite + "/pre-nixos-site.nix")).rootHashedPassword
              && c.pkgs.pre-nixos.rootKey != null
              && builtins.readFile c.pkgs.pre-nixos.rootKey == want
              && builtins.readFile c.config.services.pre-nixos.rootKey == want
              && c.config.systemd.services.pre-nixos.environment.PRE_NIXOS_AUTO_INSTALL == "1";
          in
          assert lib.assertMsg (ok "iso" && ok "sd") "a site's rootKey/autoInstall/rootHashedPassword did not reach both images";
          true;
        # The repo's own default site embeds nothing and does not auto-install.
        site-default =
          let
            settings = siteLib.resolveSettings (siteLib.readSite ./nix/site-default);
            c = mkBootConfigurationWith { format = "iso"; inherit settings; };
          in
          assert lib.assertMsg
            (settings == noSettings
              && c.pkgs.pre-nixos.rootKey == null
              && c.pkgs.pre-nixos.rootHashedPassword == null
              && !(c.config.systemd.services.pre-nixos.environment ? PRE_NIXOS_AUTO_INSTALL))
            "the default site must embed no key and leave auto-install off";
          true;
        # Typos and wrong types are evaluation errors, not ignored.
        site-validation =
          assert lib.assertMsg
            (fails (siteLib.validateSite "t" { rootkey = otherKey; })
              && fails (siteLib.validateSite "t" { rootKey = "/etc/ssh/key.pub"; })
              && fails (siteLib.validateSite "t" { rootKey = ./tests/fixtures/no-such.pub; })
              && fails (siteLib.validateSite "t" { autoInstall = "yes"; })
              && fails (siteLib.validateSite "t" { primaryConsole = "hdmi"; })
              # R-A2: only a crypt hash NixOS accepts; never a plain password.
              && fails (siteLib.validateSite "t" { rootHashedPassword = "hunter2"; })
              && fails (siteLib.validateSite "t" { rootHashedPassword = ""; })
              && fails (siteLib.validateSite "t" { rootHashedPassword = "!"; })
              && fails (siteLib.validateSite "t" { rootHashedPassword = "$1$salt$md5hashnotenabled"; })
              && fails (siteLib.validateSite "t" { rootHashedPassword = "$y$j9T$salt$hash:extra"; })
              && fails (siteLib.validateSite "t" { rootHashedPassword = "$y$j9T$salt$hash\n"; })
              && fails (siteLib.validateSite "t" { rootHashedPassword = ./tests/fixtures/other_root_key.pub; })
              && !(fails (siteLib.validateSite "t" { rootHashedPassword = "$6$rounds=5000$saltsalt$hash/hash.hash"; }))
              && fails (formatOf "dvd")
              && fails (siteLib.readSite ./tests/fixtures)
              && !(fails (siteLib.validateSite "t" { })))
            "site validation accepted an invalid setting or rejected an empty site";
          true;
        # R-C2: the last console= is the primary one (design F1/F2): serial by
        # default on the SD image, display on the ISO, and either on request.
        primary-console =
          let
            lastConsole = format: primaryConsole:
              let
                c = mkBootConfigurationWith {
                  inherit format;
                  settings = noSettings // { inherit primaryConsole; };
                };
              in
              lib.last (builtins.filter (lib.hasPrefix "console=") c.config.boot.kernelParams);
            serial = "console=ttyS0,115200n8";
            display = "console=tty0";
            got = lib.genAttrs [ "iso" "sd" ] (format: {
              default = lastConsole format null;
              serial = lastConsole format "serial";
              display = lastConsole format "display";
            });
            want = {
              iso = { default = display; inherit serial display; };
              sd = { default = serial; inherit serial display; };
            };
          in
          assert lib.assertMsg (got == want) "primary consoles: ${builtins.toJSON got}";
          true;
        # R-C2 (design §5): the serial console comes from the format's own list:
        # the only one, or the one the format names; never one outside it.
        serial-console-choice =
          let
            chosen = format: (mkBootConfigurationWith {
              inherit format;
              settings = noSettings;
            }).config.services.pre-nixos.serialConsole;
            stockSd = consolesOf stockAarch64Config.config.boot.kernelParams;
          in
          assert lib.assertMsg
            (chosen "iso" == "ttyS0,115200n8"
              && chosen "sd" == "ttyS0,115200n8"
              && builtins.elem (chosen "sd") stockSd
              && serialConsoleFor { format = "t"; consoles = [ "ttyAMA0" "tty0" ]; named = null; } == "ttyAMA0"
              && fails (serialConsoleFor { format = "t"; consoles = stockSd; named = null; })
              && fails (serialConsoleFor { format = "t"; consoles = stockSd; named = "ttyS1,115200n8"; })
              && fails (serialConsoleFor { format = "t"; consoles = [ "tty0" ]; named = null; }))
            "serial console choice: iso=${chosen "iso"} sd=${chosen "sd"} stock=${builtins.toJSON stockSd}";
          true;
        # R-A2 (design D2): nix/site.nix repeats NixOS's accepted crypt schemes,
        # since it has no pkgs; a nixpkgs update that changes them fails here.
        crypt-schemes =
          let
            enabled = system: (pkgsFor system).libxcrypt.enabledCryptSchemeIds;
          in
          assert lib.assertMsg
            (lib.all (system: enabled system == siteLib.cryptSchemeIds) [ "x86_64-linux" aarch64System ])
            "nix/site.nix cryptSchemeIds ${builtins.toJSON siteLib.cryptSchemeIds} differ from libxcrypt's ${builtins.toJSON (enabled "x86_64-linux")}";
          true;
        # Item 57 (user decision, 2026-11-16): the site is the only source of
        # settings.  The legacy PRE_NIXOS_ROOT_KEY / PRE_NIXOS_AUTO_INSTALL,
        # visible only under --impure, are refused rather than ignored, so an
        # old habit cannot build an image without the key it meant to embed.
        site-legacy-env-refused =
          let
            empty = siteLib.resolveSettings (siteLib.validateSite "t" { });
            fixture = siteLib.resolveSettings (siteLib.readSite fixtureSite);
          in
          assert lib.assertMsg
            (fails (siteLib.refuseLegacyEnv (noEnv // { rootKey = toString otherKey; }))
              && fails (siteLib.refuseLegacyEnv (noEnv // { autoInstall = "1"; }))
              && fails (siteLib.refuseLegacyEnv (noEnv // { autoInstall = "0"; }))
              && siteLib.refuseLegacyEnv noEnv
              && empty == noSettings
              && fixture.autoInstall
              && builtins.readFile fixture.rootKey == builtins.readFile (fixtureSite + "/root_key.pub"))
            "the legacy environment must be refused, and settings come from the site alone";
          true;
      };

      preInstallerConfig = mkBootConfiguration { format = "iso"; };
      preInstallerPackage = preInstallerConfig.pkgs.pre-nixos;
      aarch64Config = mkBootConfiguration { format = "sd"; };
      stockAarch64Config = nixpkgs.lib.nixosSystem {
        system = aarch64System;
        modules = stockSdImageModules;
      };

      # A boot image with the primary console that is not its format's default.
      consoleVariant = format: primaryConsole:
        (formatOf format).image (mkBootConfiguration { inherit format primaryConsole; }).config;

      # R-P2: pre-nixos must not change the stock image's boot chain or kernel
      # console parameters.  Evaluation only (no aarch64 build needed).
      bootSettings = config: {
        kernelParams = config.boot.kernelParams;
        grub = config.boot.loader.grub.enable;
        extlinux = config.boot.loader.generic-extlinux-compatible.enable;
        firmware = config.sdImage.populateFirmwareCommands;
        kernel = config.boot.kernelPackages.kernel.version;
      };
    in
    eachDefaultSystem (system:
      let
        pkgs = pkgsFor system;
        preNixosPackage =
          if system == preInstallerSystem then preInstallerPackage
          else if system == aarch64System then aarch64Config.pkgs.pre-nixos
          else makePreNixosPackage { inherit system; };
        # Item 42: write an image to removable media, from the build host
        # (plans/2026-11-11T181058Z-image-writer-design.md).  Not part of the
        # boot image.  zstd comes from the store; nix and sudo stay the host's
        # (sudo's setuid wrapper cannot come from the store).
        writeImage = pkgs.runCommand "pre-nixos-write-image-${preNixosVersion}" {
          nativeBuildInputs = [ pkgs.makeWrapper ];
        } (''
          mkdir -p $out/lib $out/bin
          cp -r ${./write_image} $out/lib/write_image
          chmod -R u+w $out/lib/write_image
          # sudo's secure_path drops PATH: the root helper runs tools by
          # absolute store path (Codex on #350).
          echo 'ZSTD = "${pkgs.zstd}/bin/zstd"' > $out/lib/write_image/_tools.py
        '' + lib.concatMapStrings ({ name, module }: ''
          cat > $out/bin/${name} <<EOF
          #!${pkgs.python3}/bin/python3 -I
          import sys
          sys.path.insert(0, "$out/lib")
          from write_image.${module} import main
          sys.exit(main())
          EOF
          chmod +x $out/bin/${name}
          wrapProgram $out/bin/${name} --prefix PATH : ${lib.makeBinPath [ pkgs.zstd ]}
        '') [ { name = "write-image"; module = "cli"; } { name = "write-image-tui"; module = "tui"; } ]);
      in {
        apps = {
          write-image = { type = "app"; program = "${writeImage}/bin/write-image"; };
          write-image-tui = { type = "app"; program = "${writeImage}/bin/write-image-tui"; };
        };
        packages = (
          if system == preInstallerSystem then {
            default = preInstallerConfig.config.system.build.isoImage;
            bootImage = preInstallerConfig.config.system.build.isoImage;
            # The same ISO with the serial console primary (R-C2; "-serial" in its name).
            bootImageSerial = consoleVariant "iso" "serial";
            # Forced to the format's default console, overriding the site
            # (write-image's explicit --console; Codex on #350).
            bootImageDisplay = consoleVariant "iso" "display";
            bootImageSdSerial = consoleVariant "sd" "serial";
            bootImageSdDisplay = consoleVariant "sd" "display";
            # The AArch64 image again, so `nix build .#bootImageSd` works on an
            # x86_64 build host (built under emulation); short attribute names
            # resolve within the host's own system (PR #319 review).
            bootImageSd = aarch64Config.config.system.build.sdImage;
            pre-nixos = preNixosPackage;
          } else if system == aarch64System then {
            default = preNixosPackage;
            pre-nixos = preNixosPackage;
            bootImageSd = aarch64Config.config.system.build.sdImage;
            # The SD image with the display primary (R-C2; "-display" in its name).
            bootImageSdDisplay = consoleVariant "sd" "display";
            bootImageSdSerial = consoleVariant "sd" "serial";
            ubootRpi4Nvme = aarch64Config.pkgs.callPackage ./nix/uboot-rpi4-nvme.nix { };
            rpi4NvmeFirmware = aarch64Config.config.services.pre-nixos.rpiFirmware;
          } else {
            default = preNixosPackage;
            pre-nixos = preNixosPackage;
          }) // { inherit writeImage; };
        checks = {
          # Task queue item 6: the package is built from what it needs, so an
          # edit to docs, notes or tests does not change it (and so the boot
          # image).  Evaluated: a docs-only edit changed the package's
          # derivation while src was the whole tree (2026-11-15).
          package-source-files = pkgs.runCommand "package-source-files" { } ''
            got=$(ls -A ${preNixosPackage.src} | tr '\n' ' ')
            echo "package source: $got"
            [ "$got" = "pre_nixos pyproject.toml " ]
            touch $out
          '';
          # Item 42: the app starts, and the root helper's bootstrap (run by
          # sudo with the store's python, -I) imports from the store.
          write-image-app = pkgs.runCommand "write-image-app" { } ''
            ${writeImage}/bin/write-image --help > help.txt
            grep -q -- "--site" help.txt
            ${pkgs.python3}/bin/python3 -I -c "import sys; sys.path.insert(0, '${writeImage}/lib'); from write_image.helper import main; sys.exit(main(sys.argv[1:]))" --help > helper.txt
            grep -q -- "--device" helper.txt
            # The helper decompresses with an empty PATH, as under sudo's secure_path.
            echo pre-nixos > card.img && ${pkgs.zstd}/bin/zstd -q card.img
            env -i ${pkgs.python3}/bin/python3 -I -c "import sys; sys.path.insert(0, '${writeImage}/lib'); from write_image import image; print(image.digest(image.image_at(__import__('pathlib').Path('card.img.zst'))))" > digest.txt
            grep -q "^(10, " digest.txt
            touch $out
          '';
          pre-nixos-propagates-required-tools =
            let
              propagatedNames =
                builtins.map
                  (drv:
                    if drv ? pname then drv.pname else (builtins.parseDrvName drv.name).name)
                  preNixosPackage.propagatedBuildInputs;
              missingTools =
                pkgs.lib.filter (tool: !(pkgs.lib.elem tool propagatedNames)) requiredToolNames;
            in
            # `assert` forces the check; a let-bound assertMsg was never
            # evaluated (verified 2026-10-19: a literal `false` still passed).
            assert pkgs.lib.assertMsg
              (missingTools == [])
              "pre-nixos must propagate required tools: ${builtins.toString missingTools}";
            pkgs.runCommand "pre-nixos-propagates-required-tools" {} ''
              touch $out
            '';
          # R-A1 (design D3): the site's hash is installed where
          # pre_nixos/root_password.py reads it, byte for byte; no site, no file.
          root-hashed-password-embedded =
            let
              hash = (siteLib.readSite fixtureSite).rootHashedPassword;
              withHash = makePreNixosPackage { inherit system; rootHashedPassword = hash; };
              without = makePreNixosPackage { inherit system; };
              rel = "${pkgs.python3.sitePackages}/pre_nixos/root_hashed_password";
            in
            pkgs.runCommand "root-hashed-password-embedded" {
              expected = pkgs.writeText "expected-hash" hash;
            } ''
              cmp ${withHash}/${rel} "$expected"
              test ! -e ${without}/${rel}
              touch $out
            '';
          # R-A2: nix/check-crypt-hash.pl accepts hashes libxcrypt can use and
          # rejects shapes the MCF pattern lets through (Codex on #345).
          crypt-hash-usable =
            let
              accept = [
                (siteLib.readSite fixtureSite).rootHashedPassword
                "$6$rounds=5000$saltsalt$Cb2cFdzqHzhfXGK9LDJBFSw0erBCBypAab../U6Ky4whArPjT0OCN.qCRgScdLxYLiQErHAwk5qRp6RD8VzsQ."
                "$2b$12$abcdefghijklmnopqrstuuoO1mim.4lLs/wxhKSFc0CfSI8Qw29Gy"
              ];
              reject = [
                "$y$invalid$salt$hash"
                "$y$j9T$Y5LoFQB1W5dkf/fSia4AG0$RT34fdiAmo.qsfnbxOlakOqbBf5uAPh6JCLP2JL"
                "$6$rounds=5000$saltsalt$hash/hash.hash"
                "$7$abc$def"
                "$2b$12$abcdefghijklmnopqrstuv$abc"
              ];
              run = expect: hash:
                let file = pkgs.writeText "hash" hash; in ''
                  if perl ${./nix/check-crypt-hash.pl} ${file} > /dev/null; then got=accept; else got=reject; fi
                  if [ "$got" != ${expect} ]; then echo "expected ${expect}, got $got, for:"; cat ${file}; echo; exit 1; fi
                '';
            in
            pkgs.runCommand "crypt-hash-usable" { nativeBuildInputs = [ pkgs.perl ]; } (
              lib.concatMapStrings (run "accept") accept
              + lib.concatMapStrings (run "reject") reject
              + "touch $out\n"
            );
        } // pkgs.lib.optionalAttrs (system == preInstallerSystem) (
          builtins.mapAttrs (name: passed: assert passed; pkgs.runCommand name { } "touch $out") siteChecks
        ) // pkgs.lib.optionalAttrs (system == preInstallerSystem) {
          # Item 49 (reqs R-S7): the module pre-nixos writes on the target
          # reports through mdadm's PROGRAM hook (no MAILADDR, which needs
          # sendmail), checks /proc/mdstat at every login, and enables
          # mdadm's daily reminder.  Its built scripts run on a degraded
          # /proc/mdstat (the user's, #344).
          raid-alerts-module =
            let
              cfg = (nixpkgs.lib.nixosSystem {
                inherit system;
                modules = [
                  ./pre_nixos/templates/pre-nixos-raid-alerts.nix
                  {
                    boot.loader.grub.enable = false;
                    fileSystems."/" = { device = "/dev/disk/by-label/slash"; fsType = "ext4"; };
                    boot.swraid.enable = true;
                    system.stateVersion = "26.05";
                  }
                ];
              }).config;
              mdadmConf = cfg.environment.etc."mdadm.conf".text;
              status = lib.removeSuffix "\n" cfg.environment.loginShellInit;
            in
            assert lib.assertMsg (!(lib.hasInfix "MAILADDR" mdadmConf)) "mdadm.conf still has MAILADDR: ${mdadmConf}";
            assert lib.assertMsg (lib.elem "timers.target" cfg.systemd.timers.mdmonitor-oneshot.wantedBy)
              "mdadm's daily reminder is not enabled";
            # The conf file carries the hook's store path as a dependency.
            pkgs.runCommand "raid-alerts-module" { conf = pkgs.writeText "mdadm.conf" mdadmConf; } ''
              printf 'md0 : active raid1 sda1[0]\n      732440576 blocks super 1.2 [2/1] [U_]\n' > mdstat
              notice=$(PRE_NIXOS_MDSTAT=$PWD/mdstat ${status})
              echo "$notice"
              case "$notice" in *"md0 is degraded (1 of 2"*) ;; *) echo "no degraded notice"; exit 1 ;; esac
              program=$(sed -n 's/^PROGRAM //p' "$conf")
              [ -x "$program" ] || { echo "no PROGRAM in mdadm.conf"; exit 1; }
              "$program" Fail /dev/md0 /dev/sdc1
              "$program" NewArray /dev/md0
              touch $out
            '';
          # Item 48 (reqs R-S6): the ISO's initrd carries the storage
          # controller drivers of modules/pre-nixos/initrd-storage-drivers.nix,
          # so their disks appear before the real root starts.
          initrd-storage-drivers =
            let
              modulesDir = preInstallerConfig.config.boot.initrd.systemd.contents."/lib".source;
              drivers = import ./modules/pre-nixos/initrd-storage-drivers.nix;
            in
            pkgs.runCommand "initrd-storage-drivers" { } (
              "failed=0\n"
              + lib.concatMapStrings (driver: ''
                if [ -z "$(find ${modulesDir}/modules -name '${driver}.ko*' | head -n 1)" ]; then
                  echo "the initrd lacks ${driver}"; failed=1
                fi
              '') drivers
              + "[ $failed = 0 ]\ntouch $out\n"
            );
          # #344: neither the image's initrd nor its system may start an md
          # array degraded on its own.  mdadm's last-resort timer (30 s) runs
          # `mdadm --run` on an incomplete array, which marks the late member
          # missing for good; on the user's PC an HBA disk appears at 68 s.
          # Both units must be masked (/dev/null) in both unit directories.
          no-degraded-md-start =
            let
              units = [ "mdadm-last-resort@.timer" "mdadm-last-resort@.service" ];
              dirs = {
                system = preInstallerConfig.config.environment.etc."systemd/system".source;
                initrd = preInstallerConfig.config.boot.initrd.systemd.contents."/etc/systemd/system".source;
              };
              checkDir = name: dir: lib.concatMapStrings (unit: ''
                target=$(readlink ${dir}/${unit} || echo missing)
                if [ "$target" != /dev/null ]; then
                  echo "${name}: ${unit} is not masked (-> $target)"; failed=1
                fi
              '') units;
            in
            pkgs.runCommand "no-degraded-md-start" { } (
              "failed=0\n"
              + lib.concatStrings (lib.mapAttrsToList checkDir dirs)
              + "[ $failed = 0 ]\ntouch $out\n"
            );
          # #320: the configuration pre-nixos writes on the target must parse
          # when it starts from nixos-generate-config's real output (fixtures
          # for each loader the generator can pick).
          installed-configuration-parses =
            pkgs.runCommand "installed-configuration-parses" {
              nativeBuildInputs = [ pkgs.python3 pkgs.nix ];
            } ''
              export HOME=$TMPDIR NIX_STATE_DIR=$TMPDIR/nix-state NIX_LOG_DIR=$TMPDIR/nix-log
              export PRE_NIXOS_LOG_FILE=$TMPDIR/pre-nixos.log PYTHONPATH=${./.}
              for variant in extlinux grub efi; do
                for kind in rpi4-uboot-extlinux nixos-default x86-bios-grub; do
                  root=$TMPDIR/$variant-$kind
                  python3 ${./tests/nix/render_installed_configuration.py} \
                    ${./tests/fixtures/nixos-generate-config}/$variant $root $kind
                  for file in $root/etc/nixos/*.nix; do
                    nix-instantiate --parse "$file" > /dev/null
                  done
                done
              done
              touch $out
            '';
          # #320, design D3: whichever loader nixos-generate-config picked,
          # the installed Pi uses extlinux, and the system evaluates.
          installed-rpi-boot-loader =
            let
              check = variant:
                let
                  config = (nixpkgs.lib.nixosSystem {
                    system = aarch64System;
                    modules = [
                      (./tests/fixtures/nixos-generate-config + "/${variant}/configuration.nix")
                      ./pre_nixos/templates/boot-rpi4-uboot-extlinux.nix
                      { fileSystems."/" = { device = "/dev/main/slash"; fsType = "ext4"; }; }
                    ];
                  }).config;
                  loader = {
                    grub = config.boot.loader.grub.enable;
                    systemdBoot = config.boot.loader.systemd-boot.enable;
                    extlinux = config.boot.loader.generic-extlinux-compatible.enable;
                    # Item 61: no FDTDIR line, so U-Boot keeps the firmware's
                    # device tree, which carries config.txt's dtparam and
                    # dtoverlay.  Until now that held only because U-Boot's
                    # fdtdir lookup failed ("Skipping fdtdir ... failure
                    # retrieving dts").  false makes nixpkgs pass -r to the
                    # extlinux builder, which then writes no FDT/FDTDIR line
                    # (generic-extlinux-compatible, nixpkgs fa13731).
                    generationDeviceTree = config.boot.loader.generic-extlinux-compatible.useGenerationDeviceTree;
                  };
                in
                assert pkgs.lib.assertMsg
                  (loader == { grub = false; systemdBoot = false; extlinux = true; generationDeviceTree = false; })
                  "${variant}: installed Pi loader is ${builtins.toJSON loader}";
                builtins.seq config.system.build.toplevel.drvPath true;
            in
            assert builtins.all check [ "extlinux" "grub" "efi" ];
            pkgs.runCommand "installed-rpi-boot-loader" {} ''
              touch $out
            '';
          # #332: the source is always identified.  The git commit when Nix
          # provides it; with --override-input it provides none (Nix 2.34), so
          # the commit's date and a hash of the source tree.
          source-id =
            let
              narHash = "sha256-hZFZSWjWD6VbgOYeI7SkBHpvUZckXZk8Aw3CWybZMQM=";
              hashPart = builtins.substring 0 8 (builtins.hashString "sha256" narHash);
            in
            assert pkgs.lib.assertMsg
              (sourceIdOf { shortRev = "abc1234"; dirtyShortRev = "x"; inherit narHash; } == "gabc1234"
                && sourceIdOf { dirtyShortRev = "abc1234-dirty"; inherit narHash; } == "gabc1234-dirty"
                && sourceIdOf { lastModifiedDate = "20261031152346"; inherit narHash; } == "20261031152346-s${hashPart}"
                && !(pkgs.lib.hasInfix "unknown" sourceRev))
              "source id: this flake is ${sourceRev}";
            pkgs.runCommand "source-id" {} ''
              touch $out
            '';
          # Both images are named after this pre-nixos (version and commit).
          image-file-names =
            let
              # The repo's empty site, explicitly, so the check holds whatever
              # site the flake is evaluated with (Codex review on #331).
              emptySite = ./nix/site-default;
              name = format: (mkBootConfiguration { inherit format; site = emptySite; }).config.image.fileName;
              want = format: extension:
                let c = (mkBootConfiguration { inherit format; site = emptySite; }).config; in
                "pre-nixos-${preNixosVersion}-${sourceRev}-${c.system.nixos.label}-${formats.${format}.system}.${extension}";
              iso = (mkBootConfiguration { format = "iso"; site = emptySite; }).config;
            in
            assert pkgs.lib.assertMsg (name "iso" == want "iso" "iso") "ISO file name is ${name "iso"}";
            assert pkgs.lib.assertMsg (name "sd" == want "sd" "img.zst") "SD file name is ${name "sd"}";
            # The version, then the commit when Nix gives one.  With any input
            # overridden (the README's site build) it gives none, and
            # sourceIdOf falls back to the commit date and a source hash
            # (#332); this check holds either way (task queue item 58).
            assert pkgs.lib.assertMsg
              (pkgs.lib.hasPrefix "pre-nixos-${preNixosVersion}-${sourceRev}-" (name "sd")
                && (self ? shortRev || self ? dirtyShortRev) == pkgs.lib.hasPrefix "g" sourceRev)
              "SD file name ${name "sd"} does not start with the pre-nixos version and source id (${sourceRev})";
            # The ISO derivation names its file from isoName, not fileName.
            assert pkgs.lib.assertMsg (iso.isoImage.isoName == name "iso")
              "isoName ${iso.isoImage.isoName} differs from image.fileName ${name "iso"}";
            # R-C2 (user request, 2026-10-31): a primary console other than the
            # format's default is in the name, after the commit.  The variant
            # packages set it whatever the site says; a site setting is tagged too.
            assert pkgs.lib.all (case:
                let
                  c = (mkBootConfiguration ({ format = case.format; site = emptySite; } // case.args)).config;
                  tagged = pkgs.lib.hasPrefix "pre-nixos-${preNixosVersion}-${sourceRev}-${case.tag}-" c.image.fileName;
                  untagged = !(pkgs.lib.hasInfix "-serial-" c.image.fileName || pkgs.lib.hasInfix "-display-" c.image.fileName);
                in
                pkgs.lib.assertMsg
                  ((if case.tag == null then untagged else tagged)
                    && c.services.pre-nixos.primaryConsole == case.primary)
                  "${case.format} ${builtins.toJSON case.args}: ${c.image.fileName}, primary ${c.services.pre-nixos.primaryConsole}")
              [
                { format = "iso"; args = { }; tag = null; primary = "display"; }
                { format = "iso"; args = { primaryConsole = "serial"; }; tag = "serial"; primary = "serial"; }
                { format = "iso"; args = { primaryConsole = "display"; }; tag = null; primary = "display"; }
                { format = "sd"; args = { }; tag = null; primary = "serial"; }
                { format = "sd"; args = { primaryConsole = "display"; }; tag = "display"; primary = "display"; }
                { format = "iso"; args = { site = ./tests/fixtures/site-serial-console; }; tag = "serial"; primary = "serial"; }
                { format = "iso"; args = { site = ./tests/fixtures/site-serial-console; primaryConsole = "display"; }; tag = null; primary = "display"; }
              ];
            # The variant packages always differ from their format's default
            # console, so they are tagged whatever the site says.
            assert pkgs.lib.assertMsg
              (pkgs.lib.hasInfix "-serial-" self.packages.${preInstallerSystem}.bootImageSerial.name
                && pkgs.lib.hasInfix "-display-" self.packages.${preInstallerSystem}.bootImageSdDisplay.name)
              "the console variant packages must carry their console in the name";
            pkgs.runCommand "image-file-names" {} ''
              touch $out
            '';
          # #323: the installed Pi's root is LVM on NVMe behind the BCM2711's
          # PCIe bridge, whose driver is a module that nixos-generate-config
          # cannot detect (it scans PCI devices, not the platform bridge).  The
          # hardware configuration below is what the generator gives the CM4:
          # `nvme` from the PCI scan.
          installed-rpi-initrd-storage =
            let
              config = (nixpkgs.lib.nixosSystem {
                system = aarch64System;
                modules = [
                  ./tests/fixtures/nixos-generate-config/extlinux/configuration.nix
                  ./pre_nixos/templates/boot-rpi4-uboot-extlinux.nix
                  {
                    boot.initrd.availableKernelModules = [ "nvme" ];
                    fileSystems."/" = { device = "/dev/main/slash"; fsType = "ext4"; };
                  }
                ];
              }).config;
              initrd = config.boot.initrd.availableKernelModules ++ config.boot.initrd.kernelModules;
              missing = builtins.filter (m: !(builtins.elem m initrd)) [ "pcie-brcmstb" "nvme" ];
            in
            assert pkgs.lib.assertMsg (missing == [ ])
              "installed Pi initrd lacks ${builtins.toString missing}";
            pkgs.runCommand "installed-rpi-initrd-storage" {} ''
              touch $out
            '';
          # R-B4 (task queue item 33): on a legacy-BIOS x86 machine the installed
          # system boots through GRUB on the plan's boot disks.  Without the
          # module, the generator's GRUB configuration fails with "You must set
          # the option 'boot.loader.grub.devices'".
          installed-bios-boot-loader =
            let
              devices = [ "/dev/disk/by-id/ata-TEST_DISK_A" "/dev/disk/by-id/ata-TEST_DISK_B" ];
              module = builtins.toFile "pre-nixos-boot.nix" (builtins.replaceStrings
                [ "@BIOS_BOOT_DEVICES@" ]
                [ "[ ${lib.concatMapStringsSep " " (d: ''"${d}"'') devices} ]" ]
                (builtins.readFile ./pre_nixos/templates/boot-x86-bios-grub.nix));
              system = nixpkgs.lib.nixosSystem {
                system = preInstallerSystem;
                modules = [
                  ./tests/fixtures/nixos-generate-config/grub/configuration.nix
                  module
                  ./pre_nixos/templates/network-networkd.nix
                  ({ lib, ... }: {
                    nixpkgs.hostPlatform = lib.mkForce preInstallerSystem;
                    fileSystems."/" = { device = "/dev/main/slash"; fsType = "ext4"; };
                    fileSystems."/boot" = { device = "/dev/disk/by-label/EFI"; fsType = "vfat"; };
                  })
                ];
              };
              inherit (system) config;
              loader = {
                grub = config.boot.loader.grub.enable;
                efiSupport = config.boot.loader.grub.efiSupport;
                systemdBoot = config.boot.loader.systemd-boot.enable;
                devices = config.boot.loader.grub.devices;
              };
            in
            assert pkgs.lib.assertMsg
              (loader == { grub = true; efiSupport = false; systemdBoot = false; inherit devices; })
              "installed BIOS loader is ${builtins.toJSON loader}";
            assert builtins.seq config.system.build.toplevel.drvPath true;
            # Plan D5: the installed system's BIOS GRUB is in the ISO's store, so a
            # BIOS install needs no network for its boot loader.
            assert pkgs.lib.assertMsg
              (config.boot.loader.grub.zfsSupport == false
                && builtins.elem system.pkgs.grub2.outPath
                  (map (dep: dep.outPath or "") preInstallerConfig.config.system.extraDependencies))
              "the ISO lacks the installed system's GRUB ${system.pkgs.grub2.name}";
            pkgs.runCommand "installed-bios-boot-loader" {} ''
              touch $out
            '';
          # #326: the installed system has one DHCP client on lan, systemd-networkd
          # (which the managed block enables), although nixos-generate-config
          # enables NetworkManager in every configuration.nix it writes.
          installed-network-single-dhcp-client =
            let
              check = variant:
                let
                  config = (nixpkgs.lib.nixosSystem {
                    system = aarch64System;
                    modules = [
                      (./tests/fixtures/nixos-generate-config + "/${variant}/configuration.nix")
                      ./pre_nixos/templates/network-networkd.nix
                      # What the managed block sets (pre_nixos/install.py).
                      {
                        networking.useNetworkd = true;
                        systemd.network.enable = true;
                        fileSystems."/" = { device = "/dev/main/slash"; fsType = "ext4"; };
                      }
                    ];
                  }).config;
                  clients = {
                    networkmanager = config.networking.networkmanager.enable;
                    networkd = config.systemd.network.enable;
                  };
                in
                pkgs.lib.assertMsg (clients == { networkmanager = false; networkd = true; })
                  "${variant}: installed DHCP clients ${builtins.toJSON clients}";
            in
            assert builtins.all check [ "extlinux" "grub" "efi" ];
            pkgs.runCommand "installed-network-single-dhcp-client" {} ''
              touch $out
            '';
          # Task queue item 52: the installed system configures lan with exactly
          # one systemd-networkd unit, holding the static address, gateway and
          # DNS, or DHCP.  networkd applies only the first unit (by name) that
          # matches, so a second one is dead configuration: a declared
          # "lan.network" was shadowed by NixOS's "40-lan.network", and DNS
          # placed in it was ignored (Codex on #351).  The managed block is
          # evaluated exactly as pre-nixos writes it (tests/fixtures/
          # managed-block, kept equal by tests/test_managed_block_golden.py).
          installed-network-units =
            let
              lib = pkgs.lib;
              eval = variant: (nixpkgs.lib.nixosSystem {
                system = "x86_64-linux";
                modules = [
                  ./tests/fixtures/nixos-generate-config/efi/configuration.nix
                  ./pre_nixos/templates/network-networkd.nix
                  (./tests/fixtures/managed-block + "/${variant}.nix")
                ];
              }).config;
              check = variant: expected:
                let
                  config = eval variant;
                  networks = lib.filterAttrs (name: _: lib.hasSuffix ".network" name) config.systemd.network.units;
                  names = builtins.attrNames networks;
                  text = (builtins.head (builtins.attrValues networks)).text;
                  resolved = config.environment.etc."systemd/resolved.conf".text;
                  missing = builtins.filter (line: !(lib.hasInfix line text)) expected.unit
                    ++ builtins.filter (line: !(lib.hasInfix line resolved)) expected.resolved;
                in
                lib.assertMsg (builtins.length names == 1 && missing == [ ])
                  "${variant}: .network units ${builtins.toJSON names}; missing ${builtins.toJSON missing}; first unit:\n${text}";
            in
            assert check "static" {
              unit = [ "Name=lan" "DHCP=no" "Address=192.0.2.10/24" "Gateway=192.0.2.1" ];
              resolved = [ "DNS=192.0.2.53" ];
            };
            assert check "dhcp" { unit = [ "Name=lan" "DHCP=" ]; resolved = [ ]; };
            pkgs.runCommand "installed-network-units" {} ''
              touch $out
            '';
          # R-S3 (task queue item 34): the boot service records pre-nixos's
          # "needs the user's answer" exit (3) as plan-only with
          # DETAIL=disk-class-unconfirmed and succeeds; other exits keep their
          # meaning.  Item 50 (R-D1-R-D3): the disk wait runs first; if it did
          # not settle (2) or failed (1), pre-nixos only plans and a forced
          # cleanup is dropped; pre-nixos's "disks changed" exit (4) is
          # plan-only too.  The real service script runs with stub commands;
          # the pre-nixos stub records its arguments and the cleanup flag.
          boot-service-status =
            let
              name = waitExit: preExit: "${toString waitExit}-${toString preExit}";
              stubs = waitExit: preExit: pkgs.runCommand "pre-nixos-stub-${name waitExit preExit}" { } ''
                mkdir -p $out/bin
                printf '#!${pkgs.runtimeShell}\nprintf "args=%%s force=%%s\\n" "$*" "''${PRE_NIXOS_FORCE_CLEANUP-}" > "$PRE_NIXOS_STATE_DIR/pre-nixos-call"\nexit ${toString preExit}\n' > $out/bin/pre-nixos
                # No existing storage: the service runs pre-nixos without --plan-only.
                printf '#!${pkgs.runtimeShell}\nexit 1\n' > $out/bin/pre-nixos-detect-storage
                printf '#!${pkgs.runtimeShell}\nexit ${toString waitExit}\n' > $out/bin/pre-nixos-wait-disks
                printf '#!${pkgs.runtimeShell}\nexit 0\n' > $out/bin/pre-nixos-console
                chmod +x $out/bin/*
              '';
              script = waitExit: preExit: pkgs.writeText "service-script-${name waitExit preExit}"
                (import ./modules/pre-nixos/service-script.nix {
                  pkgs = pkgs // {
                    pre-nixos = stubs waitExit preExit;
                    # The LAN announcement waits for an address; not under test.
                    writeShellScript = _name: _text: "${pkgs.coreutils}/bin/true";
                  };
                });
              run = waitExit: preExit: expectedStatus: expectedLines: expectedCall: ''
                state=$TMPDIR/state-${name waitExit preExit}
                set +e
                PRE_NIXOS_STATE_DIR=$state PRE_NIXOS_LOG_FILE=$TMPDIR/log PRE_NIXOS_FORCE_CLEANUP=1 \
                  ${pkgs.bash}/bin/bash ${script waitExit preExit}
                status=$?
                set -e
                echo "wait exit ${toString waitExit}, pre-nixos exit ${toString preExit}: service exit $status"
                cat "$state/storage-status" "$state/pre-nixos-call"
                [ "$status" -eq ${toString expectedStatus} ]
                ${pkgs.lib.concatMapStrings (line: ''
                  grep -qx '${line}' "$state/storage-status"
                '') expectedLines}
                grep -qx '${expectedCall}' "$state/pre-nixos-call"
              '';
              # Detection finds no storage, so a settled run is not plan-only
              # and keeps the cleanup flag the test passes in.
              settled = "args= force=1";
              planOnly = "args=--plan-only force=";
            in
            pkgs.runCommand "boot-service-status" { } ''
              set -eu
              ${run 0 3 0 [ "STATE=plan-only" "DETAIL=disk-class-unconfirmed" ] settled}
              ${run 0 0 0 [ "STATE=applied" "DETAIL=auto-applied" ] settled}
              ${run 0 1 1 [ "STATE=failed" "DETAIL=auto-applied" ] settled}
              ${run 0 4 0 [ "STATE=plan-only" "DETAIL=disks-changed" ] settled}
              ${run 2 0 0 [ "STATE=plan-only" "DETAIL=disks-unsettled" ] planOnly}
              ${run 1 0 0 [ "STATE=plan-only" "DETAIL=disk-wait-error" ] planOnly}
              touch $out
            '';
          # #324: on the installer, sshd starts once secure_ssh has hardened it,
          # not when pre-nixos.service (which runs the whole auto-install) ends;
          # and nothing starts it at boot (reqs §2.7).
          installer-sshd-start =
            let
              check = format:
                let
                  sshd = (mkBootConfiguration { inherit format; }).config.systemd.services.sshd;
                  ok = !(builtins.elem "pre-nixos.service" sshd.after)
                    && sshd.wantedBy == [ ] && sshd.requiredBy == [ ];
                in
                pkgs.lib.assertMsg ok
                  "${format}: sshd after=${builtins.toJSON sshd.after} wantedBy=${builtins.toJSON sshd.wantedBy}";
            in
            assert check "iso" && check "sd";
            pkgs.runCommand "installer-sshd-start" {} ''
              touch $out
            '';
          # R-P2 (amended for R-C2): the stock boot chain and set of consoles;
          # serial primary only appends the serial console once more.
          stock-aarch64-boot-settings =
            let
              stock = bootSettings stockAarch64Config.config;
              withConsole = primaryConsole: bootSettings (mkBootConfigurationWith {
                format = "sd";
                settings = noSettings // { inherit primaryConsole; };
              }).config;
              serialStock = stock // { kernelParams = stock.kernelParams ++ [ "console=${aarch64Config.config.services.pre-nixos.serialConsole}" ]; };
              ours = bootSettings aarch64Config.config;
            in
            assert pkgs.lib.assertMsg (withConsole "display" == stock && withConsole "serial" == serialStock && ours == serialStock)
              "pre-nixos changes the stock AArch64 boot settings beyond R-C2 (R-P2): ours=${builtins.toJSON ours} stock=${builtins.toJSON stock}";
            pkgs.runCommand "stock-aarch64-boot-settings" {} ''
              touch $out
            '';
          # #364: the SD image grows its root filesystem before assembly.
          sd-root-headroom =
            let commands = aarch64Config.config.sdImage.preBuildCommands; in
            assert pkgs.lib.assertMsg (pkgs.lib.hasInfix "sd-root-headroom.sh" commands)
              "the SD image does not run nix/sd-root-headroom.sh: ${commands}";
            # The script grows sd-image.nix's decompressed root-fs.img in place
            # and refuses a store path, which an uncompressed build would pass.
            assert pkgs.lib.assertMsg aarch64Config.config.sdImage.compressImage
              "nix/sd-root-headroom.sh needs sdImage.compressImage";
            pkgs.runCommand "sd-root-headroom" {} ''
              touch $out
            '';
          # Item 60 (reqs R-A4): both installers' initrd emergency shell is
          # reachable on the console, without a password, as their stage-2
          # console login is.  The initrd's /etc/shadow gives root an empty
          # password; NixOS's default "*" locks it (#364: "Cannot open access
          # to console, the root account is locked").
          installer-initrd-emergency-access =
            let
              shadowOf = c: c.config.boot.initrd.systemd.contents."/etc/shadow".text;
              open = c: c.config.boot.initrd.systemd.emergencyAccess == true
                && pkgs.lib.hasPrefix "root::" (shadowOf c);
            in
            assert pkgs.lib.assertMsg (open preInstallerConfig && open aarch64Config)
              "an installer's initrd emergency shell is locked: ISO ${shadowOf preInstallerConfig}, SD ${shadowOf aarch64Config}";
            pkgs.runCommand "installer-initrd-emergency-access" {} ''
              touch $out
            '';
        };
        devShells = {
          default = pkgs.mkShell {
            buildInputs = [ pkgs.python3 pkgs.python3Packages.pytest ];
          };
          bootImageTest = pkgs.mkShell {
            buildInputs = [
              pkgs.python3
              pkgs.python3Packages.pytest
              pkgs.python3Packages.pexpect
              pkgs.qemu
              pkgs.nix
            ];
            shellHook = ''
              shared_tmp=''${PRE_NIXOS_BOOT_IMAGE_TMPDIR:-/tmp/boot-image-shared-tmp}
              if [ ! -d "$shared_tmp" ]; then
                install -d -m 1777 "$shared_tmp"
              else
                chmod 1777 "$shared_tmp"
              fi
              export PRE_NIXOS_BOOT_IMAGE_TMPDIR="$shared_tmp"
              export TMPDIR="$shared_tmp"
            '';
          };
        };
      }) // {
      # Build a boot image for your own site from a flake of your own:
      #   outputs = { pre-nixos, ... }: {
      #     packages.aarch64-linux.default =
      #       pre-nixos.lib.mkBootImage { format = "sd"; site = ./.; };
      #   };
      # `format`: "iso" (x86_64-linux) or "sd" (aarch64-linux); `site`: a
      # directory with pre-nixos-site.nix (nix/site.nix); `primaryConsole`:
      # "serial" or "display", overriding the site's (R-C2).
      lib = {
        inherit mkBootConfiguration;
        mkBootImage = { format, site ? null, primaryConsole ? null }@args:
          (formatOf format).image (mkBootConfiguration args).config;
      };
      nixosModules.pre-nixos = preNixosModule;
      nixosConfigurations.pre-installer = preInstallerConfig;
      nixosConfigurations.pre-installer-aarch64 = aarch64Config;
    };
}
