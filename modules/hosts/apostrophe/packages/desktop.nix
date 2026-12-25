{ self, inputs, ... }: {

  flake.nixosModules.apostrophePackagesDesktop =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      blenderBin = pkgs.stdenv.mkDerivation (finalAttrs: {
        pname = "blender-bin";
        version = "5.3.1";
        src = pkgs.fetchurl {
          url = "https://download.blender.org/release/Blender${lib.versions.majorMinor finalAttrs.version}/blender-${finalAttrs.version}-linux-x64.tar.xz";
          sha256 = "1zl2q55q5xh96iac2jam3kcblyma85cc191y4zj5xf2v68jrk51j";
        };
        nativeBuildInputs = with pkgs; [
          makeWrapper
          patchelf
        ];
        installPhase = ''
          runHook preInstall
          mkdir -p "$out/libexec/blender" "$out/share/applications" "$out/share/icons/hicolor/scalable/apps"
          mv blender.desktop "$out/share/applications/"
          mv blender.svg "$out/share/icons/hicolor/scalable/apps/"
          cp -a . "$out/libexec/blender"

          blender="$out/libexec/blender"
          interpreter=$(cat "$NIX_CC/nix-support/dynamic-linker")
          patchelf --set-interpreter "$interpreter" "$blender/blender"
          patchelf --set-interpreter "$interpreter" "$blender"/*/python/bin/python3*
          makeWrapper "$blender/blender" "$out/bin/blender" \
            --prefix LD_LIBRARY_PATH : "/run/opengl-driver/lib:${
              lib.makeLibraryPath (
                with pkgs;
                [
                  wayland
                  libdecor
                  libx11
                  libxi
                  libxxf86vm
                  libxfixes
                  libxrender
                  libxkbcommon
                  libGLU
                  libglvnd
                  numactl
                  SDL2
                  libdrm
                  ocl-icd
                  stdenv.cc.cc.lib
                  openal
                  alsa-lib
                  pulseaudio
                  libsm
                  libice
                  zlib
                  vulkan-loader
                ]
              )
            }"
          runHook postInstall
        '';
        meta.mainProgram = "blender";
      });
      cap = pkgs.stdenv.mkDerivation (finalAttrs: {
        pname = "cap";
        version = "0.7.1";
        src = pkgs.fetchurl {
          url = "https://cdn.crabnebula.app/asset/01M9R0KDZV3BN2S780S41ANCBE";
          hash = "sha256-2KczDsuRakZt/acVVqL3SdGmTLtbL42qpOSTaZlb+HI=";
        };

        nativeBuildInputs = with pkgs; [
          autoPatchelfHook
          dpkg
          makeWrapper
        ];

        buildInputs = with pkgs; [
          alsa-lib
          libglvnd
          libva
          libx11
          libxcb
          libxkbcommon
          openssl
          pipewire
          pulseaudio
          stdenv.cc.cc.lib
          vulkan-loader
          wayland
        ];

        autoPatchelfIgnoreMissingDeps = [ "libcuda.so.1" ];

        dontConfigure = true;
        dontBuild = true;
        dontStrip = true;

        unpackPhase = ''
          runHook preUnpack
          dpkg-deb -x "$src" .
          runHook postUnpack
        '';

        installPhase = ''
          runHook preInstall
          mkdir -p "$out/bin" "$out/lib" "$out/share"
          cp -a usr/bin/Cap usr/bin/cap-cli usr/bin/cap-muxer "$out/bin/"
          cp -a usr/lib/Cap usr/lib/cap "$out/lib/"
          cp -a usr/share/. "$out/share/"

          substituteInPlace "$out/share/applications/"*.desktop \
            --replace-fail 'Exec=/usr/bin/Cap' "Exec=$out/bin/Cap"

          for bin in Cap cap-cli; do
            wrapProgram "$out/bin/$bin" \
              --prefix LD_LIBRARY_PATH : "$out/lib/cap:/run/opengl-driver/lib:${lib.makeLibraryPath finalAttrs.buildInputs}" \
              --prefix PATH : "${
                lib.makeBinPath (
                  with pkgs;
                  [
                    pulseaudio
                    tesseract
                  ]
                )
              }"
          done
          ln -s Cap "$out/bin/cap"
          runHook postInstall
        '';

        meta = {
          description = "Open-source Loom alternative for screen recording and editing";
          homepage = "https://cap.so";
          license = lib.licenses.mit;
          sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
          platforms = [ "x86_64-linux" ];
          mainProgram = "Cap";
        };
      });
      zlibrary = pkgs.stdenv.mkDerivation (finalAttrs: {
        pname = "z-library";
        version = "3.3.3";
        src = pkgs.fetchurl {
          url = "https://s3proxy-alp.cdn-zlib.sk/swfs_second_public_files/soft/desktop/Z-Library_${finalAttrs.version}_amd64.deb";
          hash = "sha512-u0tLEVYbtMlTkHK0wodcxyNuovPvjbdVoo9Mj9DcTZToCjOR2vwz8uV7GHRqypr0g7rS+q42Q3BrDxR0gfrOSg==";
        };

        nativeBuildInputs = with pkgs; [
          autoPatchelfHook
          dpkg
          makeWrapper
        ];

        buildInputs = with pkgs; [
          alsa-lib
          at-spi2-atk
          at-spi2-core
          atk
          cairo
          cups
          dbus
          expat
          gdk-pixbuf
          glib
          gtk3
          libappindicator-gtk3
          libdrm
          libgbm
          libnotify
          libsecret
          libuuid
          libx11
          libxcb
          libxcomposite
          libxcursor
          libxdamage
          libxext
          libxfixes
          libxi
          libxkbcommon
          libxkbfile
          libxrandr
          libxrender
          libxscrnsaver
          libxtst
          mesa
          nspr
          nss
          pango
          stdenv.cc.cc.lib
          systemd
          vulkan-loader
        ];

        dontConfigure = true;
        dontBuild = true;
        dontStrip = true;

        unpackPhase = ''
          runHook preUnpack
          dpkg-deb -x "$src" .
          runHook postUnpack
        '';

        installPhase = ''
          runHook preInstall
          mkdir -p "$out/opt" "$out/bin" "$out/share"
          cp -a opt/Z-Library "$out/opt/Z-Library"
          cp -a usr/share/applications "$out/share/applications"
          cp -a usr/share/icons "$out/share/icons"

          substituteInPlace "$out/share/applications/Z-Library.desktop" \
            --replace-fail 'Exec=/opt/Z-Library/Z-Library' "Exec=$out/bin/z-library"

          makeWrapper "$out/opt/Z-Library/Z-Library" "$out/bin/z-library" \
            --unset ELECTRON_RUN_AS_NODE \
            --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath finalAttrs.buildInputs}" \
            --add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto --enable-features=WaylandWindowDecorations}}"
          runHook postInstall
        '';

        meta = {
          description = "Z-Library Desktop application for Linux";
          homepage = "https://z-lib.fm";
          license = lib.licenses.unfree;
          sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
          platforms = [ "x86_64-linux" ];
          mainProgram = "z-library";
        };
      });
      whatsappSlim =
        pkgs.runCommand "apos-whatsapp-slim"
          {
            manifest = builtins.toJSON {
              manifest_version = 3;
              name = "WhatsApp Slim";
              description = "Compact the WhatsApp Web chat list and follow the system theme.";
              version = "1.0";
              content_scripts = [
                {
                  matches = [ "https://web.whatsapp.com/*" ];
                  css = [ "whatsapp.css" ];
                  js = [ "system-theme.js" ];
                  run_at = "document_start";
                }
              ];
            };
            themeScript = ''
              if (localStorage.getItem("system-theme-mode") !== "true") {
                localStorage.setItem("system-theme-mode", "true");
                location.reload();
              }
            '';
            passAsFile = [
              "manifest"
              "themeScript"
            ];
          }
          ''
            mkdir -p "$out"
            cp "$manifestPath" "$out/manifest.json"
            cp "$themeScriptPath" "$out/system-theme.js"
            cp ${./whatsapp-slim.css} "$out/whatsapp.css"
          '';
      heliumPackage = inputs.helium.packages.${pkgs.stdenv.hostPlatform.system}.default;
      heliumWebAppPolicy = pkgs.writeText "apos-helium-webapps.json" (
        builtins.toJSON { DeveloperToolsAvailability = 2; }
      );
      helium = pkgs.symlinkJoin {
        name = "apos-helium";
        paths = [ heliumPackage ];
        inherit (heliumPackage) meta;
        postBuild = ''
          rm "$out/bin/helium"
          install -m755 "${heliumPackage}/bin/helium" "$out/bin/.helium-wrapped"
          substituteInPlace "$out/bin/.helium-wrapped" \
            --replace-fail '--enable-features=WaylandWindowDecorations' \
              '--enable-features=WaylandWindowDecorations,HeliumWebPush --load-extension=${whatsappSlim}'

          cat > "$out/bin/helium" <<'EOF'
          #!${pkgs.runtimeShell}
          for arg in "$@"; do
            case "$arg" in
              --) break ;;
              --app=*)
                case "''${XDG_CONFIG_HOME:-}" in
                  /*) config_dir=$XDG_CONFIG_HOME ;;
                  *) config_dir=$HOME/.config ;;
                esac

                # Helium applies managed policies to the entire browser process.
                exec ${pkgs.bubblewrap}/bin/bwrap --bind / / --dev-bind /dev /dev \
                  --overlay-src /etc --tmp-overlay /etc \
                  --ro-bind ${heliumWebAppPolicy} /etc/chromium/policies/managed/apos-webapps.json \
                  -- @helium@ "$@" --user-data-dir="$config_dir/net.imput.helium-webapps"
                ;;
            esac
          done

          exec @helium@ "$@"
          EOF
          substituteInPlace "$out/bin/helium" --replace-fail @helium@ "$out/bin/.helium-wrapped"
          chmod +x "$out/bin/helium"
        '';
      };
    in
    {

      fonts.packages = with pkgs; [
        noto-fonts
        noto-fonts-color-emoji
        nerd-fonts.fira-code
        nerd-fonts.noto
        nerd-fonts.hack
        nerd-fonts.iosevka
        nerd-fonts.victor-mono
      ];

      programs.gpu-screen-recorder.enable = true;

      environment.pathsToLink = [ "/libexec/apos" ];
      environment.systemPackages = with pkgs; [
        # -- Web --
        google-chrome
        vivaldi
        helium
        brave-origin
        vesktop
        telegram-desktop
        phototonic
        qbittorrent-enhanced
        obsidian
        slack
        proton-vpn-cli

        # -- Multi Media --
        freetube
        vlc
        obs-studio
        cap
        kdePackages.kdenlive
        blenderBin
        losslesscut

        # -- Wayland / Hyprland --
        self.packages.${pkgs.stdenv.hostPlatform.system}.apos-desktop
        self.packages.${pkgs.stdenv.hostPlatform.system}.apos-runtime
        uwsm
        pyprland
        awww
        mpvpaper
        hyprlock
        hypridle
        hyprshot
        hyprpicker
        hyprsunset
        hyprpaper
        (pkgs.quickshell.overrideAttrs (old: {
          buildInputs = old.buildInputs ++ [ pkgs.qt6.qtquick3d ];
        }))
        grim
        slurp
        swappy
        wl-clipboard
        cliphist
        tesseract
        brightnessctl
        wlr-randr
        wl-gammactl
        matugen
        libnotify
        imagemagick
        file-roller

        # -- Audio / Media --
        wf-recorder
        playerctl
        imv
        (
          if config.apostrophe.audio.speakerTuning && config.apostrophe.audio.surroundPlayback then
            import ../audio/atmos/playback/_mpv_atmos.nix { inherit pkgs; }
          else
            mpv
        )
        pavucontrol
        pamixer
        pulseaudio

        # -- System Tray / Apps --
        networkmanagerapplet
        blueman

        # -- Qt / GTK Themes --
        qt6Packages.qt6ct
        libsForQt5.qt5ct
        libsForQt5.qtstyleplugin-kvantum
        kdePackages.qtstyleplugin-kvantum
        kdePackages.qtmultimedia
        kdePackages.qtdeclarative
        qt5.qtmultimedia
        qt6.qtmultimedia
        qt6Packages.qtmultimedia
        qt5.qtdeclarative
        qt6.qtdeclarative
        libsForQt5.qtmultimedia
        papirus-icon-theme
        capitaine-cursors
        nwg-look

        # -- System Tools --
        udiskie
        lm_sensors
        upower
        kdePackages.ark
        wireshark

        # -- Security --
        seahorse
        gnome-keyring

        # -- Documents --
        zathura
        zathuraPkgs.zathura_pdf_mupdf
        poppler-utils
        freeoffice
        zlibrary
      ];
    };
}
