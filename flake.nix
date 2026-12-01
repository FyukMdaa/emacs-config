{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
    nur = {
      url = "github:nix-community/NUR";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    twist.url = "github:emacs-twist/twist.nix";
    org-babel.url = "github:emacs-twist/org-babel";
    fmpkgs.url = "github:fyukmdaa/fmnixpkgs";
    lsp-proxy.url = "github:jadestrong/lsp-proxy";

    melpa = {
      url = "github:melpa/melpa";
      flake = false;
    };
    elpa = {
      url = "github:elpa-mirrors/elpa";
      flake = false;
    };
    nongnu = {
      url = "github:elpa-mirrors/nongnu";
      flake = false;
    };
    epkgs = {
      url = "github:emacsmirror/epkgs";
      flake = false;
    };
  };

  outputs = inputs @ {
    self,
    nixpkgs,
    flake-utils,
    nur,
    twist,
    org-babel,
    fmpkgs,
    lsp-proxy,
    ...
  }:
    flake-utils.lib.eachDefaultSystem (
      system: let
        pkgs = import nixpkgs {
          inherit system;
          config.allowUnfree = true;
          overlays = [
            nur.overlays.default
            org-babel.overlays.default
            fmpkgs.overlays.default
            (final: prev: {
              lsp-proxy = lsp-proxy.packages.${system}.default;
            })
          ];
        };

        emacsPackage = pkgs.emacs-pgtk;

        # early-init.org / init.org をtangle
        earlyInitFile = pkgs.tangleOrgBabelFile "early-init.el" ./early-init.org {};
        initFile = pkgs.tangleOrgBabelFile "init.el" ./init.org {};

        # lsp-proxyの設定
        lspProxyConf = import ./nix/lsp-proxy.nix {inherit pkgs;};

        emacsEnv = twist.lib.makeEnv {
          inherit pkgs emacsPackage;

          exportManifest = true;
          nativeCompileAheadDefault = true;

          initFiles = [initFile];
          lockDir = ./lock;

          # setup.elの設定
          initParser =
            inputs.twist.lib.parseSetup
            {
              inherit (inputs.nixpkgs) lib;
            }
            {
              packageKeyword = ":package";
              nixpkgsKeyword = ":nixpkgs";
            };
          extraPackages = ["setup"];

          # パッケージのオーバーライド設定を読み込む
          inputOverrides = import ./nix/override.nix {inherit pkgs;};

          # パッケージの取得元
          registries = import ./nix/registries.nix inputs;

          # tree-sitterとlsp-proxy
          extraSiteStartElisp = ''
            ;; tree-sitter grammars
            (add-to-list 'treesit-extra-load-path "${
              pkgs.emacs.pkgs.treesit-grammars.with-grammars (
                _:
                  builtins.filter (
                    grammar: ((grammar.meta or {}).broken or null) != true
                  )
                  pkgs.tree-sitter.allGrammars
              )
            }/lib/")

            ;; LSP Proxy
            (setq lsp-proxy-user-languages-config "${lspProxyConf.lspProxyToml}")
          '';
        };

        # nix run で利用するフォント
        fontPackages = with pkgs; [
          sfmono-square
          nerd-fonts.symbols-only
        ];

        # 上記のフォントを追加したfontconfig 設定
        fontsConf = pkgs.makeFontsConf {fontDirectories = fontPackages;};

        # `nix run .` で起動できるようにするラッパー
        package =
          pkgs.runCommandLocal "emacs-config"
          {
            nativeBuildInputs = [pkgs.makeWrapper];
            meta.mainProgram = "emacs";
          }
          ''
            mkdir -p "$out/bin" "$out/share/emacs-config"
            cp ${earlyInitFile} "$out/share/emacs-config/early-init.el"
            cp ${initFile} "$out/share/emacs-config/init.el"

            makeWrapper ${emacsEnv}/bin/emacs "$out/bin/emacs" \
              --add-flags --init-directory="$out/share/emacs-config" \
              --set FONTCONFIG_FILE ${fontsConf}
          '';
      in {
        packages.default = package;
        packages.emacsEnv = emacsEnv;
        packages.earlyInitFile = earlyInitFile;

        apps = emacsEnv.makeApps {lockDirName = "lock";};
      }
    )
    // {
      homeModules.default = import ./nix/home-module.nix {inherit self twist;};
    };
}
