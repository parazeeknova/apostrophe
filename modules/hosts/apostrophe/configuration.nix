{ self, inputs, ... }: {

  flake.nixosModules.apostropheConfiguration =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      sleepHelper = lib.getExe self.packages.${pkgs.stdenv.hostPlatform.system}.apos-sleep;
      hyprlandSession = pkgs.writeShellScript "apos-hyprland-session" ''
        exec ${lib.getExe' config.systemd.package "systemd-cat"} --identifier=uwsm \
          ${lib.getExe pkgs.uwsm} start -e -D Hyprland hyprland.desktop
      '';
    in
    {
      imports = [
        self.nixosModules.apostropheHardware
        self.nixosModules.apostropheBootSplash
        self.nixosModules.apostropheStorage
        self.nixosModules.apostropheSecrets
        self.nixosModules.apostropheWindows
        self.nixosModules.apostropheVirtualization
        inputs.home-manager.nixosModules.home-manager
        inputs.sops-nix.nixosModules.sops
        self.nixosModules.apostrophePackages
        self.nixosModules.apostropheFans
        self.nixosModules.apostropheCyberpsycosis
        self.nixosModules.apostropheGpuUnlock
        self.nixosModules.apostropheAudio
      ]
      ++ (builtins.attrValues (
        lib.filterAttrs (
          name: _:
          lib.hasPrefix "parazeeknova" name
          && !(lib.hasSuffix "Env" name || lib.hasSuffix "Aliases" name || lib.hasSuffix "Functions" name)
        ) self.nixosModules
      ));

      nix.settings.experimental-features = [
        "nix-command"
        "flakes"
      ];
      # Keep HTTP/2 enabled for fast multiplexed downloads (apos falls back
      # to HTTP/1.1 automatically on retry if a stream drops).
      nix.settings.http2 = true;
      nix.settings.connect-timeout = 30;
      nix.settings.http-connections = 50;
      nix.settings.max-substitution-jobs = 32;
      nix.settings.substituters = [
        "https://cache.nixos-cuda.org"
        "https://cache.lantian.pub/lantian"
        "https://cache.nixos.org"
      ];
      nix.settings.trusted-public-keys = [
        "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M="
        "lantian:WVGO7vsRMSEN+h7Lp7kv6SAmrkEXgUGbbXm7jMDjBuQ="
        "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
      ];
      nix.settings.trusted-users = [
        "root"
        "parazeeknova"
      ];

      apos.caretSuggestions = {
        enable = true;
        neural = true;
        personalization = true;
        tabCenter = true;
      };

      apos.bookTutor = {
        enable = true;
        llamaCuda = true;
        offline = true;
        provisionModels = true;
      };

      # Steam + Epic, with sub-feature defaults on. The GameScope session
      # stays off because greetd autologin is hardwired to Hyprland.
      apos.gaming.enable = true;

      # Full-rate tensor cores on the RTX 3060 Mobile (10de:2520). The module
      # in hardware/gpu-unlock.nix patches the missing PCI ID into nixpkgs'
      # gpu-unlock and forces NVreg_DynamicPowerManagement=0x00 so the laptop
      # dGPU cannot power off and silently drop the unlock. No gaming gain;
      # this is for local LLM/AI work. Disable by flipping this to false.
      apos.gpuUnlock.enable = true;

      # -- Boot --
      boot.loader.timeout = 0;
      boot.loader.systemd-boot.enable = false;
      boot.loader.limine.enable = true;
      boot.loader.limine.efiInstallAsRemovable = false;
      boot.loader.limine.maxGenerations = 3;
      boot.loader.limine.secureBoot = {
        enable = true;
        autoGenerateKeys = true;
        autoEnrollKeys.enable = false;
      };
      boot.loader.limine.extraConfig = ''
        quiet: yes
        ${builtins.readFile ../../../modules/features/wm/theming/limine-theme.conf}
      '';
      boot.loader.efi.canTouchEfiVariables = true;
      # BORE keeps interactive work responsive during parallel builds. The
      # v3 target matches Alder Lake's AVX2 instruction set.
      boot.kernelPackages =
        inputs.nix-cachyos-kernel.legacyPackages.${pkgs.stdenv.hostPlatform.system}.linuxPackages-cachyos-bore-lto-x86_64-v3;

      # Use BORE at boot. sched_ext remains available for workload-specific
      # trials without changing the kernel or its default scheduler.
      services.scx-loader.enable = true;
      services.scx-loader.config.default_mode = "Auto";
      # Update the lock file explicitly so the kernel and NVIDIA driver can
      # be checked together before booting into the next generation.
      system.autoUpgrade.enable = false;

      # -- Automatic cleanup --
      nix.gc.automatic = true;
      nix.gc.dates = "daily";
      # Apostrophe prunes system generations only after a healthy activation.
      nix.settings.auto-optimise-store = true;

      # -- Storage Optimization --
      services.fstrim.enable = true;

      # -- Networking --
      networking.hostName = "apostrophe";
      networking.networkmanager = {
        enable = true;
        # Keep the AX201 awake while connected, including on battery.
        wifi.powersave = false;
        wifi.scanRandMacAddress = false;
      };

      # -- Locale --
      time.timeZone = "Asia/Kolkata";
      i18n.defaultLocale = "en_IN";
      i18n.extraLocaleSettings = {
        LC_ADDRESS = "en_IN";
        LC_IDENTIFICATION = "en_IN";
        LC_MEASUREMENT = "en_IN";
        LC_MONETARY = "en_IN";
        LC_NAME = "en_IN";
        LC_NUMERIC = "en_IN";
        LC_PAPER = "en_IN";
        LC_TELEPHONE = "en_IN";
        LC_TIME = "en_IN";
      };

      # Start Hyprland on tty1 after the encrypted volumes are open.
      services.greetd = {
        enable = true;
        restart = true;
        settings = {
          general.relogin = true;
          initial_session = {
            command = "${hyprlandSession}";
            user = "parazeeknova";
          };
          default_session.command = "${lib.getExe' config.services.greetd.package "agreety"} --cmd ${hyprlandSession}";
        };
      };

      # -- Security --
      # Autologin skips PAM authentication. Pass the cached disk-unlock
      # passphrase to GNOME Keyring before the login session runs.
      security.pam.services.greetd.rules.session = {
        fde-keyring-user = {
          order = config.security.pam.services.greetd.rules.session.fde-keyring.order - 1;
          control = "[success=ignore default=1]";
          modulePath = "${config.security.pam.package}/lib/security/pam_succeed_if.so";
          args = [
            "quiet"
            "user"
            "="
            config.services.greetd.settings.initial_session.user
          ];
        };
        fde-keyring = {
          order = config.security.pam.services.greetd.rules.session.login.order - 1;
          control = "optional";
          modulePath = "${pkgs.pam_fde_boot_pw}/lib/security/pam_fde_boot_pw.so";
          args = [ "inject_for=gkr" ];
        };
      };

      security.sudo.extraConfig = ''
        Defaults pwfeedback
        Defaults insults
      '';
      security.pki.certificateFiles = [
        ../../../certs/portless-ca.pem
      ];

      # -- Services --
      services.cloudflare-warp.enable = true;
      services.gnome.gnome-keyring.enable = true;
      services.gnome.gcr-ssh-agent.enable = false;
      services.gnome.at-spi2-core.enable = true;
      services.blueman.enable = true;
      services.upower.enable = true;
      services.power-profiles-daemon.enable = false;
      services.tumbler.enable = true;
      services.gvfs.enable = true;
      services.udisks2.enable = true;
      services.asusd = {
        enable = true;
        # Stop asusd from force-switching the platform profile on AC/DC change.
        # The quickshell battery popup owns profile automation; when its
        # "auto power control" toggle is off, the manually selected profile
        # (e.g. Performance) must stick across plug/unplug. Upstream defaults
        # are change_* = true, which overrides a manual profile with Quiet
        # on battery and Performance on AC behind the widget's back.
        # Activation seeds the hardware with the 80% cap. The battery daemon
        # reapplies the saved user choice through asusd after login.
        asusdConfig.text = ''
          (
              charge_control_end_threshold: 80,
              base_charge_control_end_threshold: 80,
              disable_nvidia_powerd_on_battery: true,
              ac_command: "",
              bat_command: "",
              platform_profile_linked_epp: true,
              platform_profile_on_battery: Quiet,
              change_platform_profile_on_battery: false,
              platform_profile_on_ac: Performance,
              change_platform_profile_on_ac: false,
              profile_quiet_epp: Power,
              profile_balanced_epp: BalancePower,
              profile_custom_epp: Performance,
              profile_performance_epp: Performance,
              ac_profile_tunings: {
                  Balanced: (
                      enabled: false,
                      group: {},
                  ),
                  Performance: (
                      enabled: false,
                      group: {},
                  ),
                  Quiet: (
                      enabled: false,
                      group: {},
                  ),
              },
              dc_profile_tunings: {
                  Balanced: (
                      enabled: false,
                      group: {},
                  ),
                  Quiet: (
                      enabled: false,
                      group: {},
                  ),
                  Performance: (
                      enabled: false,
                      group: {},
                  ),
              },
              armoury_settings: {},
          )
        '';
      };
      systemd.services.asusd.restartTriggers = [ config.environment.etc."asusd/asusd.ron".source ];
      systemd.services.apos-battery-sleep = {
        description = "Record battery drain and hardware residency across sleep";
        wantedBy = [ "sleep.target" ];
        before = [ "sleep.target" ];
        path = [
          pkgs.util-linux
          pkgs.systemd
        ];
        unitConfig.StopWhenUnneeded = true;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          RuntimeDirectory = "apos-battery-sleep";
          RuntimeDirectoryPreserve = true;
          StateDirectory = "apos-battery-sleep";
          ExecStart = "${sleepHelper} before";
          ExecStop = "${sleepHelper} after";
        };
      };
      systemd.services.systemd-hibernate = {
        serviceConfig = {
          ExecStartPre = [ "${sleepHelper} hibernate-before" ];
          ExecStopPost = [ "${sleepHelper} hibernate-after" ];
        };
      };
      # NixOS hooks nvidia-hibernate/nvidia-resume to suspend and hibernate, but
      # not hybrid-sleep (which upowerd triggers on critical battery).
      systemd.services.nvidia-hibernate = {
        before = [ "systemd-hybrid-sleep.service" ];
        requiredBy = [ "systemd-hybrid-sleep.service" ];
      };
      systemd.services.nvidia-resume = {
        after = [ "systemd-hybrid-sleep.service" ];
        requiredBy = [ "systemd-hybrid-sleep.service" ];
      };
      boot.extraModprobeConfig = ''
        options nvidia NVreg_UseKernelSuspendNotifiers=0
        options nvidia NVreg_TemporaryFilePath=/var/tmp
      '';
      services.logind.settings.Login = {
        HandlePowerKey = "ignore";
        HandleLidSwitch = "suspend";
        HandleLidSwitchExternalPower = "ignore";
        HandleLidSwitchDocked = "ignore";
        InhibitDelayMaxSec = 15;
      };

      # Prevent stubborn background daemons (e.g. adb, bun/tsc) from stalling
      # poweroff/reboot for the default 90 seconds per scope.
      systemd.settings.Manager.DefaultTimeoutStopSec = "15s";
      systemd.user.settings.Manager.DefaultTimeoutStopSec = "10s";

      # Stop any running adb daemon cleanly before app scopes time out.
      systemd.user.services.apos-adb-shutdown = {
        description = "Stop adb server cleanly on session shutdown";
        wantedBy = [ "default.target" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          TimeoutStopSec = "5s";
          ExecStart = "${pkgs.coreutils}/bin/true";
          ExecStop = pkgs.writeShellScript "apos-adb-shutdown" ''
            if ${pkgs.procps}/bin/pgrep -u "$(${pkgs.coreutils}/bin/id -u)" -x adb >/dev/null 2>&1; then
              if command -v adb >/dev/null 2>&1; then
                ${pkgs.coreutils}/bin/timeout 3s adb kill-server >/dev/null 2>&1 || true
              fi
              ${pkgs.procps}/bin/pkill -TERM -u "$(${pkgs.coreutils}/bin/id -u)" -x adb >/dev/null 2>&1 || true
            fi
          '';
        };
      };

      # -- Bluetooth --
      hardware.bluetooth.enable = true;

      environment.pathsToLink = [ "/share/thumbnailers" ];

      # Event-driven Cyberpsycosis GPU/power profile & 400 MHz EC latch guard.
      apostrophe.cyberpsycosis.enable = true;

      # -- Graphics (ASUS firmware MUX set to Ultimate) --
      services.xserver.videoDrivers = [ "nvidia" ];
      hardware.graphics = {
        enable = true;
        enable32Bit = true;
        extraPackages = [ pkgs.intel-media-driver ];
      };
      services.udev.extraRules = ''
        SUBSYSTEM=="drm", ENV{DEVTYPE}=="drm_minor", KERNEL=="card[0-9]*", KERNELS=="0000:01:00.0", SYMLINK+="dri/apos-nvidia"
        SUBSYSTEM=="drm", ENV{DEVTYPE}=="drm_minor", KERNEL=="card[0-9]*", KERNELS=="0000:00:02.0", SYMLINK+="dri/apos-intel"
      '';
      hardware.nvidia = {
        modesetting.enable = true;
        prime.offload.enable = false;
        open = true;
        nvidiaSettings = true;
        videoAcceleration = true;
        powerManagement = {
          # NixOS configures VRAM preservation and the driver suspend hooks.
          enable = true;
          # Use userspace nvidia-suspend/hibernate/resume hooks instead of
          # kernel suspend notifiers (which trigger nv_restore_user_channels and
          # black-screen hangs on hybrid-sleep/hibernate with driver 620.xx).
          kernelSuspendNotifier = false;
          # Finegrained runtime PM requires PRIME offload; must stay off in dGPU-only mode.
          finegrained = false;
        };
        # Match the driver selection tested by the CachyOS Nix packaging.
        package = config.boot.kernelPackages.nvidiaPackages.latest;
        # The laptop firmware rejects nvidia-powerd's Dynamic Boost requests.
        dynamicBoost.enable = false;
        # Keep the dGPU initialized when the graphical session has no clients.
        nvidiaPersistenced = true;
      };

      system.systemBuilderCommands = ''
        printf '%s\n' ${lib.escapeShellArg config.hardware.nvidia.package.version} > "$out/nvidia-driver-version"
      '';

      # Utilize all 20 threads per build (cores = 0) while capping concurrent
      # jobs to keep peak C++/Rust linking within 30 GiB RAM.
      nix.settings.max-jobs = 8;
      nix.settings.cores = 0;

      # -- Input --
      services.libinput.enable = true;

      # -- User --
      users.users."parazeeknova" = {
        isNormalUser = true;
        uid = 1000;
        description = "przknv.cc";
        linger = true;
        extraGroups = [
          "networkmanager"
          "wheel"
          "podman"
          "libvirtd"
          "kvm"
          "adbusers"
        ];
        shell = pkgs.fish;
      };

      users.groups.adbusers = { };

      # -- Polkit & Sudo rules for systemctl --
      security.sudo.extraRules = [
        {
          users = [ "parazeeknova" ];
          commands = [
            {
              command = "/run/current-system/sw/bin/systemctl";
              options = [ "NOPASSWD" ];
            }
          ];
        }
      ];
      security.polkit.extraConfig = ''
        polkit.addRule(function(action, subject) {
            if ((action.id == "org.freedesktop.systemd1.manage-units" ||
                 action.id == "org.freedesktop.systemd1.manage-unit-files") &&
                subject.user == "parazeeknova") {
                return polkit.Result.YES;
            }
        });
      '';

      # -- Misc --
      nixpkgs.config.allowUnfree = true;
      environment.sessionVariables.NIXPKGS_ALLOW_UNFREE = "1";
      nixpkgs.config.android_sdk.accept_license = true;
      nixpkgs.config.permittedInsecurePackages = [
        "electron-40.10.5"
        "electron-39.8.10"
        "electron-39.8.1"
      ];
      nixpkgs.overlays = [
        inputs.vscode-insiders.overlays.default
        (final: prev: {
          # Existing browser keys live in Default Keyring. Unlock that
          # collection with the same PAM passphrase as the Login collection.
          gnome-keyring = prev.gnome-keyring.overrideAttrs (oldAttrs: {
            patches = (oldAttrs.patches or [ ]) ++ [ ./gnome-keyring-unlock-default.patch ];
          });
          # gnustep-base 1.29.0 fails to build with Clang 23: the
          # constant-string configure probe fails -Wincompatible-pointer-types
          # and NSBackgroundActivityScheduler.h puts __block on an ivar.
          gnustep-base = prev.gnustep-base.overrideAttrs (oldAttrs: {
            postPatch = (oldAttrs.postPatch or "") + ''
              substituteInPlace config/config.constant-string-class.m \
                --replace-fail 'FooConstantString *string = @"Antonio Valente";' \
                               'FooConstantString *string = (FooConstantString *)@"Antonio Valente";'
              substituteInPlace Headers/Foundation/NSBackgroundActivityScheduler.h \
                --replace-fail 'BLOCK_SCOPE GSScheduledBlock _block;' \
                               'GSScheduledBlock _block;'
            '';
          });
          # nixpkgs overrides pname from `uefi_firmware` to
          # `uefi-firmware-parser`, which breaks pythonMetadataCheckPhase
          # because the wheel metadata stays `uefi_firmware`.
          uefi-firmware-parser = prev.uefi-firmware-parser.overrideAttrs {
            dontCheckPythonMetadata = true;
          };
          # nixpkgs switched nixComponents_git to libgit2_2 (2.0.0), which
          # breaks devenv 2.4.0's pinned cachix/nix 2.35 fork. Pin devenv's
          # nixComponents_git scope back to libgit2 1.9.x without affecting
          # nixVersions.nixComponents_git elsewhere.
          devenv = prev.devenv.override {
            nixVersions = prev.nixVersions // {
              nixComponents_git = prev.nixVersions.nixComponents_git.overrideScope (
                _: _: {
                  libgit2 = prev.libgit2;
                }
              );
            };
          };
          # turbo-unwrapped 2.11.14 uses #![feature(box_patterns)], which was
          # removed in Rust 1.100.0 (superseded by deref_patterns).
          turbo-unwrapped = prev.turbo-unwrapped.overrideAttrs (oldAttrs: {
            postPatch = (oldAttrs.postPatch or "") + ''
              substituteInPlace crates/turborepo-cache/src/lib.rs \
                --replace-fail '#![feature(box_patterns)]' ""
              substituteInPlace crates/turborepo-cache/src/multiplexer.rs \
                --replace-fail $'Err(CacheError::ApiClientError(\n                    box turborepo_api_client::Error::CacheDisabled { .. },\n                    ..,\n                )) =>' \
                               'Err(CacheError::ApiClientError(err, ..)) if matches!(err.as_ref(), turborepo_api_client::Error::CacheDisabled { .. }) =>' \
                --replace-fail $'Some(Err(CacheError::ApiClientError(\n                box turborepo_api_client::Error::CacheDisabled { .. },\n                ..,\n            ))) =>' \
                               'Some(Err(CacheError::ApiClientError(err, ..))) if matches!(err.as_ref(), turborepo_api_client::Error::CacheDisabled { .. }) =>'
              substituteInPlace crates/turborepo-lsp/src/lib.rs \
                --replace-fail '#![feature(box_patterns)]' "" \
                --replace-fail 'Err(DaemonConnectorError::Handshake(box DaemonError::VersionMismatch(message))) => {' \
                               'Err(DaemonConnectorError::Handshake(err)) if matches!(err.as_ref(), DaemonError::VersionMismatch(_)) => { let DaemonError::VersionMismatch(message) = err.as_ref() else { unreachable!() };'
            '';
          });
          hyprland = prev.hyprland.overrideAttrs (oldAttrs: {
            buildInputs = (oldAttrs.buildInputs or [ ]) ++ [ prev.glaze ];
            patches = (oldAttrs.patches or [ ]) ++ [ ./hyprland-startup-wallpaper.patch ];
            postPatch = (oldAttrs.postPatch or "") + ''
              sed -i 's/find_package(glaze 7\.\.\.<8 QUIET)/find_package(glaze QUIET)/g' CMakeLists.txt
            '';
          });
        })
      ];
      programs.nix-ld = {
        enable = true;
        libraries = with pkgs; [
          stdenv.cc.cc.lib
          zlib
          glib
          libx11
          libxi
          libxtst
          libxext
          libxrandr
          libxcursor
          libxfixes
          libxrender
          libxcomposite
          libxdamage
          libxcb
          libxkbcommon
          libxkbfile
          libxshmfence
          alsa-lib
          libdrm
          libgbm
          mesa
          nss
          nspr
          cairo
          pango
          atk
          at-spi2-atk
          at-spi2-core
          gtk3
          gdk-pixbuf
          udev
          vulkan-loader
          libGL
          openssl
          curl
        ];
      };

      # -- Fix hardcoded /usr/share/applications for non-Nix binaries --
      systemd.tmpfiles.rules = [
        "d /usr/share 0755 root root -"
        "L /usr/share/applications - - - - /run/current-system/sw/share/applications"
      ];

      # NixOS replaces /bin with a link to usr/bin and expects only sh in
      # the old directory. Install Bash at its destination before that swap.
      system.activationScripts.binsh.deps = [ "binbash" ];
      system.activationScripts.binbash = lib.stringAfter [ "stdio" ] ''
        mkdir -p -m 0755 /usr/bin
        ln -sfn ${pkgs.bashInteractive}/bin/bash /usr/bin/.bash.tmp
        mv -T /usr/bin/.bash.tmp /usr/bin/bash

        # Remove only our legacy Bash link, including after a failed swap.
        for dir in /bin /.bin.tmp; do
          if [ -d "$dir" ] && [ ! -L "$dir" ]; then
            case "$(readlink "$dir/bash" || true)" in
              /nix/store/*-bash-interactive-*/bin/bash) rm -- "$dir/bash" ;;
            esac
          fi
        done
        if [ -L /bin ] && [ -d /.bin.tmp ] && [ ! -L /.bin.tmp ]; then
          rmdir /.bin.tmp
        fi
      '';

      environment.etc."apostrophe-version".text = lib.trim (builtins.readFile ../../../VERSION) + "\n";

      system.stateVersion = "27.05";
    };
}
