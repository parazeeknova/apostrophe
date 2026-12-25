{ self, inputs, ... }: {

  flake.nixosModules.apostrophePackagesDev =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      herdr = pkgs.stdenv.mkDerivation rec {
        pname = "herdr";
        version = "0.9.5";

        src = pkgs.fetchurl {
          url = "https://github.com/herdrdev/herdr/releases/download/v${version}/herdr-linux-x86_64";
          sha256 = "17cjb6gxh2wna8vv4bil82dz0qflfrpjcckwswc037jaifyfin8l";
        };

        dontUnpack = true;

        installPhase = ''
          install -m755 -D $src $out/bin/herdr
        '';
      };
      terminal-browser = pkgs.stdenv.mkDerivation rec {
        pname = "terminal-browser";
        version = "0.19.0";

        src = pkgs.fetchurl {
          url = "https://github.com/zenbu-labs/terminal-browser/releases/download/v${version}/terminal-browser-linux-x64.tar.gz";
          sha256 = "0yyss5r9fmxnf4lqng0pwf0sq5mk8y31wysaspqjvi85g4dnci4j";
        };

        nativeBuildInputs = with pkgs; [
          autoPatchelfHook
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
          mesa
          nspr
          nss
          pango
          systemd
          libx11
          libxcomposite
          libxdamage
          libxext
          libxfixes
          libxrandr
          libxcb
          libxkbfile
          libxcursor
          libxi
          libxrender
          libxtst
          libxscrnsaver
          libxkbcommon
          libdrm
          libgbm
          vulkan-loader
          stdenv.cc.cc.lib
        ];

        sourceRoot = "terminal-browser";

        installPhase = ''
          mkdir -p $out/opt/terminal-browser $out/bin
          cp -r * $out/opt/terminal-browser/

          chmod +x $out/opt/terminal-browser/bin/terminal-browser
          find $out/opt/terminal-browser/electron -type f \( -name "electron" -o -name "pixel" \) -exec chmod +x {} +

          makeWrapper $out/opt/terminal-browser/bin/terminal-browser $out/bin/terminal-browser \
            --prefix LD_LIBRARY_PATH : "${pkgs.lib.makeLibraryPath buildInputs}"
        '';
      };
      terminal-code = pkgs.stdenv.mkDerivation rec {
        pname = "terminal-code";
        version = "0.4.7";

        src = pkgs.fetchurl {
          url = "https://github.com/zenbu-labs/terminal-code/releases/download/v${version}/tode-linux-x64.tar.gz";
          sha256 = "0rfqvnjaff0jx9ai52435aykijib3fvgzich6hrrbdfd3pai47c2";
        };

        nativeBuildInputs = with pkgs; [
          autoPatchelfHook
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
          mesa
          nspr
          nss
          pango
          systemd
          libx11
          libxcomposite
          libxdamage
          libxext
          libxfixes
          libxrandr
          libxcb
          libxkbfile
          libxcursor
          libxi
          libxrender
          libxtst
          libxscrnsaver
          libxkbcommon
          libdrm
          libgbm
          vulkan-loader
          stdenv.cc.cc.lib
        ];

        sourceRoot = "tode";

        installPhase = ''
          mkdir -p $out/opt/terminal-code $out/bin
          cp -r * $out/opt/terminal-code/

          find $out/opt/terminal-code -type f -name "electron" -exec chmod +x {} +
          chmod +x $out/opt/terminal-code/bin/tode 2>/dev/null || true

          makeWrapper $out/opt/terminal-code/bin/tode $out/bin/tode \
            --set TODE_INSTALL_ROOT "$out/opt/terminal-code" \
            --set TODE_TERMINAL_BROWSER_BIN "${terminal-browser}/bin/terminal-browser" \
            --prefix LD_LIBRARY_PATH : "${pkgs.lib.makeLibraryPath buildInputs}"

          ln -s $out/bin/tode $out/bin/terminal-code
        '';
      };
      bun = pkgs.bun.overrideAttrs (oldAttrs: rec {
        pname = "bun";
        version = "1.5.0";
        src = pkgs.fetchurl {
          url = "https://github.com/oven-sh/bun/releases/download/bun-v${version}/bun-linux-x64.zip";
          sha256 = "13ivad1jr0ms3np8kj3rn61w6l9qfnppf68zyh5xvhqj63a710m8";
        };
      });
      gitkraken = pkgs.gitkraken.overrideAttrs (oldAttrs: rec {
        version = "12.8.0";

        src = pkgs.fetchzip {
          url = "https://api.gitkraken.dev/releases/production/linux/x64/${version}/gitkraken-amd64.tar.gz";
          hash = "sha256-fUHxMBDMfW0QfdeUy7f6R1Oi88eCqILA9I/kEOXa2b8=";
        };

        postFixup = ''
          pushd $out/share/gitkraken
          for file in gitkraken chrome-sandbox chrome_crashpad_handler; do
            patchelf --set-interpreter "$(cat $NIX_CC/nix-support/dynamic-linker)" $file
          done

          for file in $(find . -type f \( -name \*.node -o -name gitkraken -o -name chrome-sandbox -o -name chrome_crashpad_handler -o -name git -o -name git-\* -o -name scalar -o -name \*.so\* \) ); do
            patchelf --set-rpath ${oldAttrs.libPath}:$out/share/gitkraken $file || true
          done
          popd

          # SSL and permissions fix for bundled nodegit (removed in 12.8.0+)
          nodegit_dir="$out/share/gitkraken/resources/app.asar.unpacked/node_modules/@axosoft/nodegit/build/Release"
          if [ -d "$nodegit_dir" ]; then
            pushd "$nodegit_dir"
            mv nodegit-x64-ubuntu-20.node nodegit-x64-ubuntu-20-ssl-1.1.1.node
            mv nodegit-x64-ubuntu-20-ssl-static.node nodegit-x64-ubuntu-20.node
            chmod 755 nodegit-x64-ubuntu-20.node
            popd
          fi

          # Devendor bundled git
          rm -rf $out/share/gitkraken/resources/app.asar.unpacked/git
          ln -s ${pkgs.git} $out/share/gitkraken/resources/app.asar.unpacked/git

          makeWrapper $out/share/gitkraken/gitkraken $out/bin/gitkraken \
            --set GIT_SSL_CAINFO "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt" \
            "''${gappsWrapperArgs[@]}"
        '';
      });
      t3code = pkgs.appimageTools.wrapType2 rec {
        pname = "t3code";
        version = "0.1.18-nightly.20261225.6774";

        src = pkgs.fetchurl {
          url = "https://github.com/pingdotgg/t3code/releases/download/v${version}/T3-Code-Nightly-x86_64.AppImage";
          hash = "sha512-jiBoQfaZeMQMP5AMC6Au/05hCjEl22f3BnGejQL/lp15E7CEKyo4iOMnIxXwxm03QO3ZjxYCgsK32ND92ejzsg==";
        };

        extraPkgs =
          pkgs: with pkgs; [
            stdenv.cc.cc.lib
          ];

        extraInstallCommands =
          let
            extracted = pkgs.appimageTools.extract { inherit pname version src; };
          in
          ''
            mv $out/bin/t3code $out/bin/.t3code-unwrapped
            cat << 'WRAPPER' > $out/bin/t3code
            #!/usr/bin/env bash
            if [ -r /run/secrets/openrouter-api-key ]; then export OPENROUTER_API_KEY="$(cat /run/secrets/openrouter-api-key)"; fi
            if [ -r /run/secrets/context7-api-key ]; then export CONTEXT7_API_KEY="$(cat /run/secrets/context7-api-key)"; fi
            if [ -r /run/secrets/github-token ]; then export GITHUB_PERSONAL_ACCESS_TOKEN="$(cat /run/secrets/github-token)"; fi
            if [ -r /run/secrets/tinyfish-api-key ]; then export TINYFISH_API_KEY="$(cat /run/secrets/tinyfish-api-key)"; fi
            if [ -r /run/secrets/anthropic-api-key ]; then export ANTHROPIC_API_KEY="$(cat /run/secrets/anthropic-api-key)"; fi
            exec "$(dirname "$0")/.t3code-unwrapped" "$@"
            WRAPPER
            chmod +x $out/bin/t3code

            ln -s t3code $out/bin/t3code-desktop
            ln -s t3code $out/bin/t3

            mkdir -p $out/share/applications $out/share/icons
            cp -r ${extracted}/usr/share/icons $out/share/
            cp ${extracted}/t3code.desktop $out/share/applications/
            substituteInPlace $out/share/applications/t3code.desktop \
              --replace-fail "Exec=AppRun" "Exec=t3code"
          '';
      };
    in
    {
      programs.java = {
        enable = true;
        package = pkgs.jdk21;
      };

      environment.sessionVariables = {
        GHIDRA_INSTALL_DIR = "/run/current-system/sw/lib/ghidra";
        JAVA_HOME = "${pkgs.jdk21.home}";
      };

      environment.systemPackages = with pkgs; [
        devenv
        devin-cli
        wrangler
        agent-browser
        herdr
        terminal-browser
        terminal-code
        appimage-run
        cloudflare-cli
        awscli2
        google-cloud-sdk

        # -- Languages --
        nodejs
        typescript
        typescript-language-server
        # python3.14-3.14.11-doc fails under Sphinx 9.2.0
        # (FileNotFoundError: 'tools/static/search_scorer.js').
        # Drop only the passthru `doc` output here to avoid rebuilding python3.
        (removeAttrs python3 [ "doc" ])
        rustup
        go
        zig
        zigimports
        zig-zlint
        jdk21

        # -- Package Managers --
        uv
        pnpm
        bun
        yarn
        biome
        turbo
        lefthook
        bubblewrap
        t3code

        # -- Build Tools --
        (lib.lowPrio gcc)
        llvmPackages.clang
        clang-tools
        gnumake
        cmake
        pkg-config
        openssl

        # -- Nix --
        nix-output-monitor
        nixfmt
        nil
        cachix

        # -- Apps --
        opencode-desktop
        vscode-fhs
        vscode-insiders
        kitty
        act
        actionlint
        inputs.antigravity-nix.packages.${pkgs.stdenv.hostPlatform.system}.google-antigravity-cli

        # -- Dev Tools --
        mise
        ghidra-bin
        hopper
        zed-editor
        jadx
        binwalk
        github-cli
        lazygit
        gitkraken
        difftastic
        diff-so-fancy

        # -- Tools --
        procps
        xvfb
        xvfb-run
        httpie
        tmux
        tmuxPlugins.cpu
        tmuxPlugins.yank
        tmuxPlugins.battery
        tmuxPlugins.continuum
        tmuxPlugins.resurrect
        tmuxPlugins.catppuccin
        tmuxPlugins.sessionist
        tmuxPlugins.tmux-floax
        tmuxPlugins.online-status
        tmuxPlugins.tmux-sessionx
      ];
    };
}
