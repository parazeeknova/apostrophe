{ self, inputs, ... }:

let
  repo = "/home/parazeeknova/apostrophe";
  helixDir = "${repo}/modules/features/shell/helix";
in
{
  flake.nixosModules.parazeeknovaHelix =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    {
      home-manager.users.parazeeknova =
        { config, pkgs, ... }:
        let
          inherit (config.lib.file) mkOutOfStoreSymlink;
        in
        {
          programs.helix = {
            enable = true;
            defaultEditor = false;

            extraPackages = with pkgs; [
              # C / C++
              clang-tools
              # Java
              jdk
              jdt-language-server
              google-java-format
              # Rust
              rust-analyzer
              rustfmt
              # TS / JS / Web
              typescript-language-server
              vscode-langservers-extracted
              biome
              prettier
              # Nix
              nixd
              nixfmt
            ];

            settings = {
              theme = "matugen";

              editor = {
                line-number = "relative";
                mouse = true;
                true-color = true;
                bufferline = "multiple";
                color-modes = true;
                cursorline = true;
                auto-format = true;
                auto-completion = true;
                completion-trigger-len = 1;
                popup-border = "all";
                rulers = [ 100 ];
                scrolloff = 6;
                end-of-line-diagnostics = "hint";

                cursor-shape = {
                  insert = "bar";
                  normal = "block";
                  select = "underline";
                };

                file-picker = {
                  hidden = false;
                };

                indent-guides = {
                  render = true;
                  character = "│";
                  skip-levels = 1;
                };

                inline-diagnostics = {
                  cursor-line = "hint";
                  other-lines = "error";
                };

                lsp = {
                  display-messages = true;
                  display-inlay-hints = true;
                };

                soft-wrap = {
                  enable = true;
                };

                statusline = {
                  left = [
                    "mode"
                    "spinner"
                    "file-name"
                    "read-only-indicator"
                    "file-modification-indicator"
                  ];
                  center = [ "diagnostics" ];
                  right = [
                    "selections"
                    "primary-selection-length"
                    "position"
                    "file-encoding"
                    "file-line-ending"
                    "file-type"
                  ];
                  separator = "│";
                  mode = {
                    normal = "NORMAL";
                    insert = "INSERT";
                    select = "SELECT";
                  };
                };

                whitespace = {
                  render = {
                    space = "none";
                    tab = "all";
                    newline = "none";
                  };
                  characters = {
                    tab = "→";
                  };
                };
              };
            };

            languages = {
              language-server = {
                clangd = {
                  command = "clangd";
                  args = [
                    "--background-index"
                    "--clang-tidy"
                    "--header-insertion=iwyu"
                    "--completion-style=detailed"
                    "--fallback-style=llvm"
                  ];
                };

                jdtls = {
                  command = "jdtls";
                };

                rust-analyzer = {
                  command = "rust-analyzer";
                  config = {
                    check.command = "clippy";
                    inlayHints = {
                      bindingModeHints.enable = true;
                      closingBraceHints.minLines = 10;
                      parameterHints.enable = true;
                      typeHints.enable = true;
                    };
                  };
                };

                typescript-language-server = {
                  command = "typescript-language-server";
                  args = [ "--stdio" ];
                  config = {
                    typescript.inlayHints = {
                      includeInlayParameterNameHints = "all";
                      includeInlayVariableTypeHints = true;
                      includeInlayFunctionParameterTypeHints = true;
                      includeInlayPropertyDeclarationTypeHints = true;
                      includeInlayReturnTypeHints = true;
                    };
                    javascript.inlayHints = {
                      includeInlayParameterNameHints = "all";
                      includeInlayVariableTypeHints = true;
                    };
                  };
                };

                biome = {
                  command = "biome";
                  args = [ "lsp-proxy" ];
                };

                vscode-json-language-server = {
                  command = "vscode-json-language-server";
                  args = [ "--stdio" ];
                };

                vscode-html-language-server = {
                  command = "vscode-html-language-server";
                  args = [ "--stdio" ];
                };

                vscode-css-language-server = {
                  command = "vscode-css-language-server";
                  args = [ "--stdio" ];
                };

                nixd = {
                  command = "nixd";
                  config.nixd.formatting.command = [ "nixfmt" ];
                };
              };

              language = [
                {
                  name = "c";
                  auto-format = true;
                  language-servers = [ "clangd" ];
                  formatter = {
                    command = "clang-format";
                  };
                }
                {
                  name = "cpp";
                  auto-format = true;
                  language-servers = [ "clangd" ];
                  formatter = {
                    command = "clang-format";
                  };
                }
                {
                  name = "java";
                  auto-format = true;
                  indent = {
                    tab-width = 4;
                    unit = "    ";
                  };
                  language-servers = [ "jdtls" ];
                  formatter = {
                    command = "google-java-format";
                    args = [ "-" ];
                  };
                }
                {
                  name = "rust";
                  auto-format = true;
                  language-servers = [ "rust-analyzer" ];
                  formatter = {
                    command = "rustfmt";
                    args = [ "--edition=2024" ];
                  };
                }
                {
                  name = "javascript";
                  auto-format = true;
                  language-servers = [
                    "typescript-language-server"
                    "biome"
                  ];
                  formatter = {
                    command = "biome";
                    args = [
                      "format"
                      "--stdin-file-path"
                      "file.js"
                    ];
                  };
                }
                {
                  name = "jsx";
                  auto-format = true;
                  language-servers = [
                    "typescript-language-server"
                    "biome"
                  ];
                  formatter = {
                    command = "biome";
                    args = [
                      "format"
                      "--stdin-file-path"
                      "file.jsx"
                    ];
                  };
                }
                {
                  name = "typescript";
                  auto-format = true;
                  language-servers = [
                    "typescript-language-server"
                    "biome"
                  ];
                  formatter = {
                    command = "biome";
                    args = [
                      "format"
                      "--stdin-file-path"
                      "file.ts"
                    ];
                  };
                }
                {
                  name = "tsx";
                  auto-format = true;
                  language-servers = [
                    "typescript-language-server"
                    "biome"
                  ];
                  formatter = {
                    command = "biome";
                    args = [
                      "format"
                      "--stdin-file-path"
                      "file.tsx"
                    ];
                  };
                }
                {
                  name = "json";
                  auto-format = true;
                  language-servers = [ "vscode-json-language-server" ];
                }
                {
                  name = "html";
                  auto-format = true;
                  language-servers = [ "vscode-html-language-server" ];
                }
                {
                  name = "css";
                  auto-format = true;
                  language-servers = [ "vscode-css-language-server" ];
                }
                {
                  name = "nix";
                  auto-format = true;
                  language-servers = [ "nixd" ];
                  formatter = {
                    command = "nixfmt";
                  };
                }
              ];
            };
          };

          xdg.configFile = {
            "helix/themes/matugen.toml".source =
              mkOutOfStoreSymlink "${config.home.homeDirectory}/.cache/apos/theme/helix/themes/matugen.toml";
            "helix/themes/matugen.toml.template".source =
              mkOutOfStoreSymlink "${helixDir}/themes/matugen.toml.template";
          };
        };
    };
}
