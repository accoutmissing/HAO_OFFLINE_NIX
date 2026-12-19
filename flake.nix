{
  description = "Admin's HAO NixOS configuration";

  inputs = {
    # 滚动源，与 Home Manager master 对齐
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko/v1.13.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # 不 follow nixpkgs：保留上游锁才能命中 noctalia.cachix.org 预编译缓存
    noctalia = {
      url = "github:noctalia-dev/noctalia/v5.6.0";
    };

    # 不 follow nixpkgs：避免工具链随滚动源破坏构建
    oh-my-pi = {
      url = "github:can1357/oh-my-pi/v19.4.5";
    };

    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-wsl = {
      url = "github:nix-community/NixOS-WSL/main";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixcraft = {
      url = "github:Biaogo/nixcraft";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    { self, nixpkgs, home-manager, disko, treefmt-nix, nixos-wsl, ... }@inputs:
    let
      inherit (nixpkgs) lib;
      system = "x86_64-linux";
      # EFI 镜像构建用的是 buildPackages.mtools，overlay 同样作用于 buildPackages
      mtoolsSecurityOverlay = import ./lib/mtools-overlay.nix { inherit lib; };
      securityOverlay = _final: prev: (mtoolsSecurityOverlay _final prev) // {
        # 若 Nix 落入受 GHSA-jwvx-xq5j-gc56 影响的区间则 fail closed
        nixVersions =
          let
            stableNixVersion = prev.nixVersions.stable.version;
          in
          if lib.versionAtLeast stableNixVersion "2.35.0"
            && lib.versionOlder stableNixVersion "2.35.3" then
            throw "Nix ${stableNixVersion} is in affected range 2.35.0–2.35.2 for GHSA-jwvx-xq5j-gc56 (CVE-2026-110450); use a fixed nixpkgs/Nix release."
          else
            prev.nixVersions;
      };
      securityPackageModule = { pkgs, ... }: {
        nixpkgs.overlays = [ securityOverlay ];
        nix.package = pkgs.nixVersions.stable;
        # git 模式不含被忽略的 secrets/；能看到它说明正以 path: 模式求值，凭据已进 store
        assertions = [
          {
            assertion = !(builtins.pathExists ./secrets);
            message = ''
              ⛔ 仓库内存在 secrets/，且当前以 path: 模式求值：其中的凭据已被复制进
              全员可读的 /nix/store。请运行 bash scripts/setup.sh 把它迁到
              ~/.config/hao-secrets，轮换泄漏的凭据，然后 sudo nix-collect-garbage。
            '';
          }
        ];
      };
      pkgs = import nixpkgs {
        inherit system;
        overlays = [ securityOverlay ];
      };
      mylib = import ./lib { inherit lib; };
      myvars = import ./vars { };

      baseModules = [
        securityPackageModule
        ./modules/nixos/base
        ./modules/nixos/desktop
        disko.nixosModules.default
        home-manager.nixosModules.home-manager
        {
          home-manager = {
            useGlobalPkgs = true;
            useUserPackages = true;
            extraSpecialArgs = { };
          };
        }
      ];

      mkSystem = hostname: extraModules:
        let
          hostVars = myvars // { inherit hostname; };
          args = inputs // {
            inherit inputs mylib system;
            myvars = hostVars;
          };
        in
        lib.nixosSystem {
          inherit system;
          specialArgs = args;
          modules = baseModules ++ [
            ./hosts/${hostname}
            {
              home-manager = {
                extraSpecialArgs = args;
                users.${myvars.username} = import ./home/linux;
              };
            }
          ] ++ extraModules;
        };

      treefmtEval = treefmt-nix.lib.evalModule pkgs ./treefmt.nix;

      # 安装介质（全屏 TUI + Disko + Flake 安装）
      mkInstaller = offlineHost: lib.nixosSystem {
        inherit system;
        specialArgs = inputs // {
          inherit inputs self system offlineHost;
        };
        modules = [ securityPackageModule ./installer/iso.nix ];
      };
      haoInstaller = mkInstaller null;
      haoDesktopInstaller = mkInstaller "HAO_DESKTOP";
      haoLaptopInstaller = mkInstaller "HAO_OFFLINE";
    in
    {
      nixosConfigurations = {
        HAO_OFFLINE = mkSystem "HAO_OFFLINE" [ ];
        HAO_DESKTOP = mkSystem "HAO_DESKTOP" [ ];

        # 安装 ISO 不继承 base/desktop 模块
        HAO_INSTALLER = haoInstaller;
        HAO_INSTALLER_OFFLINE_DESKTOP = haoDesktopInstaller;
        HAO_INSTALLER_OFFLINE_LAPTOP = haoLaptopInstaller;

        # WSL：无引导/桌面，不用 base/desktop 模块，但共用 home/linux 以保持 shell 一致
        HAO_WSL = lib.nixosSystem {
          inherit system;
          specialArgs = inputs // {
            inherit inputs mylib system;
            myvars = myvars // { hostname = "HAO_WSL"; };
          };
          modules = [
            securityPackageModule
            nixos-wsl.nixosModules.default
            home-manager.nixosModules.home-manager
            {
              home-manager = {
                useGlobalPkgs = true;
                useUserPackages = true;
                extraSpecialArgs = inputs // {
                  inherit inputs mylib system;
                  myvars = myvars // { hostname = "HAO_WSL"; };
                };
                users.${myvars.username} = import ./home/linux;
              };
            }
            ./hosts/HAO_WSL
          ];
        };
      };

      packages.${system} = {
        disko = disko.packages.${system}.disko;
        hao-installer-iso = haoInstaller.config.system.build.isoImage;
        hao-installer-offline-desktop-iso = haoDesktopInstaller.config.system.build.isoImage;
        hao-installer-offline-laptop-iso = haoLaptopInstaller.config.system.build.isoImage;
      };

      formatter.${system} = treefmtEval.config.build.wrapper;

      devShells.${system}.default = pkgs.mkShell {
        name = "nixos-config";
        buildInputs = [
          treefmtEval.config.build.wrapper
          pkgs.statix
          pkgs.deadnix
        ];
        shellHook = ''
          echo "🔧 NixOS 配置开发环境"
          echo "   nix fmt         格式化所有 .nix 文件"
          echo "   statix check .  检查无用代码"
          echo "   nix flake check 全量验证"
        '';
      };

      checks.${system} = {
        formatting = treefmtEval.config.build.check self;
        desktop-support = import ./tests/desktop-support.nix {
          inherit lib pkgs;
          laptopConfig = self.nixosConfigurations.HAO_OFFLINE.config;
          desktopConfig = self.nixosConfigurations.HAO_DESKTOP.config;
        };
        installer-failure-handling = pkgs.runCommand "installer-failure-handling"
          { nativeBuildInputs = [ pkgs.bash pkgs.coreutils pkgs.gnugrep ]; }
          ''
            bash ${./tests/installer-run-phase.sh} ${./installer/scripts/hao-installer.sh}
            touch "$out"
          '';
        installer-downloads = pkgs.runCommand "installer-downloads"
          { nativeBuildInputs = [ pkgs.bash pkgs.coreutils pkgs.gnugrep pkgs.gawk ]; }
          ''
            bash ${./tests/installer-downloads.sh} ${./installer/scripts/hao-installer.sh}
            touch "$out"
          '';
        installer-ventoy = pkgs.runCommand "installer-ventoy"
          { nativeBuildInputs = [ pkgs.python3 pkgs.bash ]; }
          ''
            python3 ${./tests/test-ventoy-parent.py} ${./installer/scripts/hao-installer.sh}
            touch "$out"
          '';
        invariants = import ./tests/invariants.nix {
          inherit lib pkgs myvars;
          repoRoot = self.outPath;
          configurations = self.nixosConfigurations;
          flakeCheckNames = builtins.attrNames self.checks.${system};
        };
      };

      # 重型 VM 测试与 CI 批量求值入口，不进 nix flake check
      legacyPackages.${system} = {
        vmTests.installer-vm = import ./tests/installer-vm.nix {
          inherit lib pkgs;
          disko = inputs.disko.packages.${system}.disko;
          installerConfig = haoInstaller.config;
        };
        ciClosureDrvPaths = {
          desktop = self.nixosConfigurations.HAO_DESKTOP.config.system.build.toplevel.drvPath;
          laptop = self.nixosConfigurations.HAO_OFFLINE.config.system.build.toplevel.drvPath;
          wsl = self.nixosConfigurations.HAO_WSL.config.system.build.toplevel.drvPath;
          iso = self.packages.${system}.hao-installer-iso.drvPath;
          offlineDesktopIso = self.packages.${system}.hao-installer-offline-desktop-iso.drvPath;
          offlineLaptopIso = self.packages.${system}.hao-installer-offline-laptop-iso.drvPath;
        };
      };
    };

  # 须与 vars/default.nix 一致；供首次引导 / ISO 构建使用
  nixConfig = {
    substituters = [
      "https://mirrors.tuna.tsinghua.edu.cn/nix-channels/store"
      "https://mirrors.ustc.edu.cn/nix-channels/store"
      "https://cache.nixos.org"
      "https://nix-community.cachix.org"
      "https://noctalia.cachix.org"
    ];
    trusted-public-keys = [
      "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      "noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4="
    ];
  };
}
