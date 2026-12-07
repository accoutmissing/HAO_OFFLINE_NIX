# 全主机属性测试与历史 Bug 回归不变量套件
# 覆盖全部 6 个 nixosConfigurations 与 18 类历史真实故障，纯 Nix 求值 + 零 VM 秒级验收。
{ lib, pkgs, configurations, myvars }:

let
  allHosts = configurations;
  allHostNames = builtins.attrNames allHosts;
  desktopHostNames = [ "HAO_OFFLINE" "HAO_DESKTOP" ];
  persistentHostNames = [ "HAO_OFFLINE" "HAO_DESKTOP" "HAO_WSL" ];

  stripTrailingSlash = s:
    if lib.hasSuffix "/" s then
      builtins.substring 0 (builtins.stringLength s - 1) s
    else
      s;

  indexOf = elem: list:
    let
      len = builtins.length list;
      go = i:
        if i >= len then -1
        else if builtins.elemAt list i == elem then i
        else go (i + 1);
    in
    go 0;

  hasDuplicates = list: (builtins.length (lib.unique list)) != (builtins.length list);

  extractDiskoLabels = diskoPath:
    let
      diskoCfg = import diskoPath;
      parts = builtins.attrValues diskoCfg.disko.devices.disk.main.content.partitions;
      extractFromArgs = args:
        let
          len = builtins.length args;
          go = i:
            if i + 1 >= len then [ ]
            else
              let cur = builtins.elemAt args i;
              in
              (if cur == "-L" || cur == "-n" then [ (builtins.elemAt args (i + 1)) ] else [ ])
              ++ go (i + 1);
        in
        go 0;
    in
    lib.concatMap (part: extractFromArgs (part.content.extraArgs or [ ])) parts;

  extractFsLabels = cfg:
    let
      devs = map (fs: fs.device or "") (builtins.attrValues cfg.fileSystems);
      prefix = "/dev/disk/by-label/";
    in
    lib.unique (map (d: lib.removePrefix prefix d) (builtins.filter (lib.hasPrefix prefix) devs));

  # 单主机通用不变量
  perHostChecks = lib.concatMap
    (name:
      let
        cfg = allHosts.${name}.config;
        subsRaw = cfg.nix.settings.substituters;
        subsNorm = map stripTrailingSlash subsRaw;
        tunaIdx = indexOf "https://mirrors.tuna.tsinghua.edu.cn/nix-channels/store" subsNorm;
        ustcIdx = indexOf "https://mirrors.ustc.edu.cn/nix-channels/store" subsNorm;
        officialIdx = indexOf "https://cache.nixos.org" subsNorm;
        keys = cfg.nix.settings.trusted-public-keys;
        trustedUsers = cfg.nix.settings.trusted-users;
        mtoolsVer = allHosts.${name}.pkgs.mtools.version;
        nixVer = cfg.nix.package.version;
      in
      [
        {
          id = "${name}:substituters-unique";
          ok = !(hasDuplicates subsNorm);
          msg = "Duplicate substituters after slash normalization: ${builtins.toJSON subsRaw}";
        }
        {
          id = "${name}:substituters-cn-mirror-priority";
          ok = tunaIdx >= 0 && ustcIdx >= 0 && officialIdx >= 0 && tunaIdx < officialIdx && ustcIdx < officialIdx;
          msg = "CN mirrors must precede cache.nixos.org: ${builtins.toJSON subsRaw}";
        }
        {
          id = "${name}:trusted-public-keys-unique";
          ok = !(hasDuplicates keys);
          msg = "Duplicate trusted-public-keys: ${builtins.toJSON keys}";
        }
        {
          id = "${name}:official-cachix-keys-present";
          ok = lib.all (k: builtins.elem k keys) myvars.cachixTrustedPublicKeys;
          msg = "Missing or corrupted trusted public key in ${builtins.toJSON keys}";
        }
        {
          id = "${name}:trusted-users-unique";
          ok = !(hasDuplicates trustedUsers);
          msg = "Duplicate trusted-users: ${builtins.toJSON trustedUsers}";
        }
        {
          id = "${name}:root-ssh-keys-empty";
          ok = (builtins.length (cfg.users.users.root.openssh.authorizedKeys.keys or [ ])) == 0;
          msg = "root must never have SSH authorizedKeys";
        }
        {
          id = "${name}:no-insecure-packages";
          ok = (cfg.nixpkgs.config.permittedInsecurePackages or [ ]) == [ ];
          msg = "permittedInsecurePackages must be empty";
        }
        {
          id = "${name}:mtools-cve-2026-118384-fixed";
          ok = lib.versionAtLeast mtoolsVer "4.0.50";
          msg = "mtools ${mtoolsVer} is below 4.0.50";
        }
        {
          id = "${name}:nix-cve-2026-110450-fixed";
          ok = !(lib.versionAtLeast nixVer "2.35.0" && lib.versionOlder nixVer "2.35.3");
          msg = "Nix ${nixVer} is in vulnerable 2.35.0-2.35.2 range";
        }
      ])
    allHostNames;

  # 持久化主机不变量（GC + allowUnfree）
  persistentChecks = lib.concatMap
    (name:
      let
        cfg = allHosts.${name}.config;
        hasGc = (cfg.nix.gc.automatic or false)
          || (builtins.elem "timers.target" (cfg.systemd.timers.nixos-generation-prune.wantedBy or [ ]));
      in
      [
        {
          id = "${name}:gc-policy-present";
          ok = hasGc;
          msg = "Persistent host must have automatic GC or generation-prune timer";
        }
        {
          id = "${name}:allow-unfree";
          ok = cfg.nixpkgs.config.allowUnfree or false;
          msg = "Persistent host sharing home/linux must set allowUnfree = true";
        }
      ])
    persistentHostNames;

  # 桌面主机通用不变量
  desktopChecks = lib.concatMap
    (name:
      let
        cfg = allHosts.${name}.config;
        admin = cfg.users.users.${myvars.username};
        hm = cfg.home-manager.users.${myvars.username};
        niriKdl = hm.xdg.configFile."niri/config.kdl".text;
        pruneScript = cfg.systemd.services.nixos-generation-prune.script;
        sysPkgNames = map (p: p.pname or (p.name or "")) cfg.environment.systemPackages;
        diskoLabels = extractDiskoLabels (../hosts + "/${name}/disko-config.nix");
        fsLabels = extractFsLabels cfg;
      in
      [
        {
          id = "${name}:secrets-outside-store";
          ok = (admin.hashedPassword or null) == null
            && lib.hasPrefix "/var/lib/hao-secrets/" (admin.hashedPasswordFile or "")
            && !(cfg.users.mutableUsers or true);
          msg = "Admin password must use hashedPasswordFile under /var/lib/hao-secrets/ with mutableUsers=false";
        }
        {
          id = "${name}:fast-sqlite-locked-prune";
          ok = lib.hasInfix "sqlite3 -readonly" pruneScript
            && lib.hasInfix "flock -n" pruneScript
            && lib.hasInfix "nix-build" pruneScript;
          msg = "nixos-generation-prune must use sqlite3 fast query, flock, and nix-build guard";
        }
        {
          id = "${name}:public-dns-and-wifi-powersave-off";
          ok = (builtins.length (cfg.networking.networkmanager.insertNameservers or [ ])) >= 2
            && (cfg.networking.networkmanager.wifi.powersave or true) == false
            && (cfg.systemd.services.NetworkManager-wait-online.enable or true) == false;
          msg = "Desktop host must pin public DNS, disable WiFi powersave, and not block boot on wait-online";
        }
        {
          id = "${name}:noctalia-nonblocking-and-no-dock";
          ok = (hm.programs.noctalia.settings.dock.enabled or true) == false
            && lib.hasInfix ''spawn-at-startup "noctalia"'' niriKdl
            && !(lib.hasInfix "exec noctalia" niriKdl);
          msg = "Noctalia must disable empty dock and start immediately without blocking sleep loop";
        }
        {
          id = "${name}:noctalia-greeter-unified";
          ok = (cfg.services.displayManager.noctalia-greeter.enable or false)
            && !(cfg.services.displayManager.regreet.enable or false)
            && lib.hasInfix "noctalia-greeter-session" (cfg.services.greetd.settings.default_session.command or "");
          msg = "Desktop host must use noctalia-greeter (not cage/regreet)";
        }
        {
          id = "${name}:nvtop-non-deprecated";
          ok = builtins.elem "nvtop" sysPkgNames;
          msg = "Desktop host should use top-level pkgs.nvtop instead of deprecated nvtopPackages.*";
        }
        {
          id = "${name}:disko-labels-match-hardware-config";
          ok = lib.all (lbl: builtins.elem lbl diskoLabels) fsLabels;
          msg = "fileSystems by-label (${builtins.toJSON fsLabels}) not subset of disko labels (${builtins.toJSON diskoLabels})";
        }
      ])
    desktopHostNames;

  # 特定主机硬件/环境防回归不变量
  laptop = allHosts.HAO_OFFLINE.config;
  desktop = allHosts.HAO_DESKTOP.config;
  wsl = allHosts.HAO_WSL.config;

  specificChecks = [
    {
      id = "HAO_OFFLINE:greeter-pinned-to-igpu";
      ok = (laptop.systemd.services.greetd.environment.WLR_DRM_DEVICES or "")
        == "/dev/dri/by-path/pci-0000:00:02.0-card";
      msg = "HAO_OFFLINE greetd must pin WLR_DRM_DEVICES to Intel iGPU (avoid modeset=0 dGPU)";
    }
    {
      id = "HAO_OFFLINE:pascal-proprietary-580-and-6.18";
      ok = laptop.hardware.nvidia.open == false
        && laptop.hardware.nvidia.branch == "legacy_580"
        && lib.hasPrefix "nvidia-x11-580." laptop.hardware.nvidia.package.name
        && lib.hasPrefix "6.18." laptop.boot.kernelPackages.kernel.version;
      msg = "HAO_OFFLINE must lock open=false, legacy_580, and Linux 6.18 LTS";
    }
    {
      id = "HAO_OFFLINE:clamshell-server-no-sleep-and-wifi-pwr-off";
      ok = !(laptop.systemd.targets.sleep.enable or true)
        && !(laptop.systemd.targets.suspend.enable or true)
        && !(laptop.systemd.targets.hibernate.enable or true)
        && !(laptop.systemd.targets.hybrid-sleep.enable or true)
        && !(laptop.systemd.targets.suspend-then-hibernate.enable or true)
        && (laptop.services.logind.settings.Login.HandleLidSwitch or "") == "ignore"
        && (laptop.services.logind.settings.Login.IdleAction or "") == "ignore"
        && (laptop.services.tlp.settings.WIFI_PWR_ON_AC or "") == "off"
        && (laptop.services.tlp.settings.WIFI_PWR_ON_BAT or "") == "off";
      msg = "HAO_OFFLINE must keep clamshell server hardening and TLP WiFi power saving off";
    }
    {
      id = "HAO_DESKTOP:ada-open-and-6.18";
      ok = desktop.hardware.nvidia.open == true
        && lib.hasPrefix "6.18." desktop.boot.kernelPackages.kernel.version;
      msg = "HAO_DESKTOP must keep nvidia.open=true and Linux 6.18 LTS";
    }
    {
      id = "HAO_WSL:uid-getty-and-hindsight-init-guards";
      ok = (wsl.users.users.${myvars.username}.uid or 1000) != 1000
        && !(wsl.users.mutableUsers or true)
        && (wsl.users.allowNoPasswordLogin or false)
        && !(wsl.systemd.services."getty@tty1".enable or true)
        && builtins.elem "hindsight-db-init.service" (wsl.systemd.services.hindsight.after or [ ])
        && builtins.elem "hindsight-db-init.service" (wsl.systemd.services.hindsight.wants or [ ]);
      msg = "HAO_WSL regressed on uid!=1000, getty@tty1 mask, or hindsight-db-init ordering";
    }
  ];

  allChecks = perHostChecks ++ persistentChecks ++ desktopChecks ++ specificChecks;
  failures = builtins.filter (c: !c.ok) allChecks;
  report =
    if failures == [ ] then
      "PASSED ${toString (builtins.length allChecks)} cross-host invariant & bug-regression assertions\n"
      + lib.concatMapStringsSep "\n" (c: "  [OK] ${c.id}") allChecks + "\n"
    else
      throw (
        "Invariant check failed (${toString (builtins.length failures)}/${toString (builtins.length allChecks)}):\n"
        + lib.concatMapStringsSep "\n" (c: "  [FAIL] ${c.id}: ${c.msg}") failures
      );
in
pkgs.writeText "hao-invariants" report
