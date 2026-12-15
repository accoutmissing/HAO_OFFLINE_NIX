# 全主机属性测试与历史 Bug 回归不变量套件
# 覆盖全部 6 个 nixosConfigurations 与全量历史真实故障，纯 Nix 求值 + 零 VM 秒级验收。
{ lib, pkgs, configurations, myvars, repoRoot, flakeCheckNames ? [ ] }:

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

  # 仓库级静态与 CI 供应链不变量
  flakeLock = builtins.fromJSON (builtins.readFile ../flake.lock);
  flakeRaw = import ../flake.nix;
  treefmtCfg = import ../treefmt.nix;
  checkYmlText = builtins.readFile ../.github/workflows/check.yml;
  workflowFiles = builtins.attrNames (builtins.readDir ../.github/workflows);
  workflowUsesLines = lib.concatMap
    (wf:
      let
        lines = lib.splitString "\n" (builtins.readFile (../.github/workflows + "/${wf}"));
      in
      builtins.filter (l: builtins.match ".*uses:[[:space:]]+.*" l != null) lines)
    workflowFiles;
  isPinnedAction = line:
    (builtins.match ".*uses:[[:space:]]+\./\.github/workflows/.*" line != null)
    || (builtins.match ".*uses:[[:space:]]+[^@[:space:]]+@[0-9a-f]{40}([[:space:]]+#.*)?$" line != null);
  unpinnedActions = builtins.filter (l: !(isPinnedAction l)) workflowUsesLines;

  repoChecks = [
    {
      id = "repo:flake-lock-noctalia-and-omp-unfollowed";
      ok = !(builtins.isList (flakeLock.nodes.noctalia.inputs.nixpkgs or null))
        && !(builtins.isList (flakeLock.nodes.oh-my-pi.inputs.nixpkgs or null));
      msg = "noctalia and oh-my-pi must NOT follow root nixpkgs (preserves Cachix hits & toolchain lock)";
    }
    {
      # Nix 要求 nixConfig 是字面量，无法 import vars，所以这份列表只能重复；
      # 本条是唯一防止两份漂移的检查。
      id = "repo:flake-nixConfig-matches-vars";
      ok = (flakeRaw.nixConfig.substituters or [ ]) == myvars.cachixSubstituters
        && (flakeRaw.nixConfig.trusted-public-keys or [ ]) == myvars.cachixTrustedPublicKeys;
      msg = "flake.nix nixConfig drifted from vars/default.nix substituters/cachixTrustedPublicKeys";
    }
    {
      # 安装器 TUI 依赖 CJK 字体，缺了会退回方框。
      id = "repo:installer-cjk-fonts";
      ok = builtins.any (p: (p.pname or p.name or "") == "noto-fonts-cjk-sans")
        allHosts.HAO_INSTALLER.config.fonts.packages;
      msg = "installer ISO must ship noto-fonts-cjk-sans";
    }
    {
      id = "repo:treefmt-shfmt-pinned";
      ok = (treefmtCfg.programs.shfmt.indent_size or 0) == 2
        && (treefmtCfg.programs.shfmt.simplify or false) == true;
      msg = "treefmt.nix must pin shfmt indent_size=2 and simplify=true";
    }
    {
      id = "repo:ci-check-yml-covers-all-flake-checks";
      ok = lib.all (chk: lib.hasInfix ".#checks.x86_64-linux.${chk}" checkYmlText) flakeCheckNames;
      msg = "Some flake checks are missing from .github/workflows/check.yml: ${builtins.toJSON flakeCheckNames}";
    }
    {
      # 两台主机的 NVIDIA 内核模块都必须针对锁定内核真正编译，而不只是求值。
      id = "repo:ci-builds-every-nvidia-module";
      ok = lib.hasInfix "HAO_OFFLINE.config.hardware.nvidia.package.mod" checkYmlText
        && lib.hasInfix "HAO_DESKTOP.config.hardware.nvidia.package.open" checkYmlText;
      msg = "check.yml must build the NVIDIA kernel module of both HAO_OFFLINE (proprietary) and HAO_DESKTOP (open)";
    }
    {
      id = "repo:ci-all-actions-sha-pinned";
      ok = unpinnedActions == [ ];
      msg = "Unpinned GitHub Actions found: ${builtins.toJSON unpinnedActions}";
    }
    {
      id = "repo:disko-single-source-of-truth";
      ok = (import ../hosts/HAO_OFFLINE/disko-config.nix) == (import ../installer/disko-full-disk.nix { })
        && (import ../hosts/HAO_DESKTOP/disko-config.nix) == (import ../installer/disko-full-disk.nix { });
      msg = "Host disko-config.nix drifted from installer/disko-full-disk.nix";
    }
    {
      # ESP 必须是 1G：512M 在本仓库的多代内核 + initrd 下经常写满。
      id = "repo:installer-esp-1g";
      ok =
        (import ../installer/disko-full-disk.nix { }).disko.devices.disk.main.content.partitions.ESP.size
        == "1G";
      msg = "installer/disko-full-disk.nix ESP must stay 1G";
    }
  ];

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
          msg = "mtools ${mtoolsVer} is vulnerable to CVE-2026-118384";
        }
        {
          id = "${name}:nix-cve-2026-110450-safe";
          ok = !(lib.versionAtLeast nixVer "2.35.0" && lib.versionOlder nixVer "2.35.3");
          msg = "Nix ${nixVer} is in vulnerable 2.35.0-2.35.2 range";
        }
      ])
    allHostNames;

  # 持久主机（含 HAO_WSL）不变量
  persistentChecks = lib.concatMap
    (name:
      let
        cfg = allHosts.${name}.config;
        hmCfg = cfg.home-manager.users.${myvars.username};
      in
      [
        {
          id = "${name}:allowUnfree-enabled";
          ok = cfg.nixpkgs.config.allowUnfree or false;
          msg = "Persistent host must enable nixpkgs.config.allowUnfree";
        }
        {
          id = "${name}:stateVersion-aligned-26.05";
          ok = cfg.system.stateVersion == "26.05" && hmCfg.home.stateVersion == "26.05";
          msg = "NixOS (${cfg.system.stateVersion}) and HM (${hmCfg.home.stateVersion}) stateVersion must both be 26.05";
        }
        {
          id = "${name}:zsh-no-double-compinit-or-promptinit";
          ok = (cfg.programs.zsh.enable or false)
            && !(cfg.programs.zsh.enableCompletion or true)
            && (cfg.programs.zsh.promptInit or "x") == ""
            && lib.hasInfix "compinit -C" (hmCfg.programs.zsh.completionInit or "")
            && !(lib.hasInfix "[[ -n" (hmCfg.programs.zsh.completionInit or ""));
          msg = "System zsh must disable enableCompletion & promptInit, and HM must use array-glob compinit -C";
        }
        {
          id = "${name}:starship-precompiled-init";
          ok = !(hmCfg.programs.starship.enableZshIntegration or true)
            && lib.hasInfix "starship-init.zsh" (hmCfg.programs.zsh.initContent or "");
          msg = "Starship Zsh init must be precompiled in Nix store instead of eval-forking on every shell start";
        }
      ])
    persistentHostNames;

  # 桌面主机（HAO_OFFLINE / HAO_DESKTOP）不变量
  haoAgentScript = builtins.readFile ../scripts/hao-agent.sh;
  desktopChecks = lib.concatMap
    (name:
      let
        cfg = allHosts.${name}.config;
        hmCfg = cfg.home-manager.users.${myvars.username};
        admin = cfg.users.users.${myvars.username};
        pruneScript = cfg.systemd.services.nixos-generation-prune.script;
        niriKdl = hmCfg.xdg.configFile."niri/config.kdl".text or "";
        sysPkgNames = map (p: p.pname or (p.name or "")) cfg.environment.systemPackages;
        diskoLabels = extractDiskoLabels (../hosts + "/${name}/disko-config.nix");
        fsLabels = extractFsLabels cfg;
        sudoCmds = lib.concatMap
          (rule: map (c: if builtins.isAttrs c then c.command else c) (rule.commands or [ ]))
          (cfg.security.sudo.extraRules or [ ]);
        etInst = cfg.services.easytier.instances.hao_link or { };
      in
      [
        {
          id = "${name}:ssh-hardened";
          ok = (cfg.services.openssh.enable or false)
            && !(cfg.services.openssh.settings.PasswordAuthentication or true)
            && !(cfg.services.openssh.settings.KbdInteractiveAuthentication or true)
            && (cfg.services.openssh.settings.PermitRootLogin or "") == "no";
          msg = "OpenSSH must enforce key-only auth and PermitRootLogin=no";
        }
        {
          id = "${name}:root-only-via-intranet-hermes";
          ok = cfg.security.sudo.wheelNeedsPassword
            && !(builtins.elem "@wheel" cfg.nix.settings.trusted-users)
            && !(builtins.elem myvars.username cfg.nix.settings.trusted-users)
            && lib.all (rule: !(builtins.elem myvars.username (rule.users or [ ])) && !(builtins.elem "%wheel" (rule.groups or [ ])))
            (cfg.security.sudo.extraRules or [ ])
            && !(builtins.elem "wheel" (cfg.users.users.hermes.extraGroups or [ ]))
            && lib.all (k: lib.hasPrefix ''from="10.144.144.*" '' k)
            (cfg.users.users.hermes.openssh.authorizedKeys.keys or [ ]);
          msg = "admin must need a password for sudo and not be a Nix trusted-user; passwordless root only for intranet-restricted hermes";
        }
        {
          id = "${name}:sudo-no-nix-store-paths";
          ok = lib.all (cmd: !(lib.hasInfix "/nix/store/" cmd)) sudoCmds;
          msg = "security.sudo.extraRules must never hardcode /nix/store/ paths: ${builtins.toJSON sudoCmds}";
        }
        {
          id = "${name}:secrets-outside-store";
          ok = (admin.hashedPassword or null) == null
            && lib.hasPrefix "/var/lib/hao-secrets/" (admin.hashedPasswordFile or "")
            && !(cfg.users.mutableUsers or true);
          msg = "Admin password must use hashedPasswordFile under /var/lib/hao-secrets/ with mutableUsers=false";
        }
        {
          id = "${name}:easytier-secret-via-envfile-only";
          ok = (builtins.length (etInst.environmentFiles or [ ])) > 0
            && (etInst.settings.network_secret or null) == null;
          msg = "EasyTier must load network_secret from root-only environmentFiles, never inline in Nix store";
        }
        {
          id = "${name}:ai-agent-dst-default-and-backends";
          ok = lib.hasInfix "dst" (hmCfg.home.activation.haoAgentDefault.data or "")
            && lib.all (b: lib.hasInfix b haoAgentScript) [ "codex" "opencode" "omp" "dst" ];
          msg = "AI agent must seed dst default and support codex/opencode/omp/dst";
        }
        {
          id = "${name}:fast-sqlite-locked-prune";
          ok = lib.hasInfix "sqlite3 -readonly" pruneScript
            && lib.hasInfix "flock -n" pruneScript
            && lib.hasInfix "nix-build" pruneScript;
          msg = "nixos-generation-prune must use sqlite3 fast query, flock, and nix-build guard (never O(N) du -s)";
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
          ok = (hmCfg.programs.noctalia.settings.dock.enabled or true) == false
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
          # root 必须能进 emergency shell（sulogin 只认 root 密码），但密码只来自
          # root-only 文件，且 SSH 永远不允许 root。
          id = "${name}:root-rescue-shell-available";
          ok = (cfg.users.users.root.hashedPassword or null) != "!"
            && lib.hasPrefix "/var/lib/hao-secrets/" (cfg.users.users.root.hashedPasswordFile or "")
            && (cfg.services.openssh.settings.PermitRootLogin or "") == "no"
            && cfg.systemd.enableEmergencyMode;
          msg = "root must have a rescue password from /var/lib/hao-secrets (emergency mode) and stay barred from SSH";
        }
        {
          id = "${name}:systemd-boot-editor-disabled";
          ok = !cfg.boot.loader.systemd-boot.editor;
          msg = "systemd-boot editor allows an init=/bin/sh root bypass; keep it disabled";
        }
        {
          id = "${name}:greetd-auto-restart";
          ok = cfg.services.greetd.restart;
          msg = "greetd must restart after a greeter crash, otherwise the machine is left on a black tty";
        }
        {
          id = "${name}:memory-and-disk-pressure-guards";
          ok = cfg.systemd.oomd.enable && cfg.systemd.oomd.enableUserSlices
            && (cfg.nix.settings.min-free or 0) > 0
            && (cfg.nix.settings.max-free or 0) > (cfg.nix.settings.min-free or 0)
            && cfg.services.btrfs.autoScrub.enable
            && cfg.services.smartd.enable;
          msg = "Need systemd-oomd user slices, Nix min-free/max-free, monthly Btrfs scrub and smartd";
        }
        {
          # 代理由 nix-daemon-proxy-detect 运行时写入 EnvironmentFile；静态写死会在
          # Clash 未运行时让所有非镜像下载失败。
          id = "${name}:nix-daemon-proxy-not-hardcoded";
          ok = !(cfg.systemd.services.nix-daemon.environment ? http_proxy)
            && !(cfg.systemd.services.nix-daemon.environment ? https_proxy)
            && cfg.systemd.services ? nix-daemon-proxy-detect;
          msg = "nix-daemon proxy must be auto-detected at runtime, never hardcoded in its environment";
        }
        {
          # EasyTier 网段在三处字面量写死：hermes 的 from=、sshd AllowUsers、
          # 笔记本的服务/VNC 防火墙。只校验三处仍指向同一个 /24，不引入共享
          # 变量（那会改动系统配置，风险更大）。
          id = "${name}:easytier-cidr-consistent";
          ok =
            let
              keys = cfg.users.users.hermes.openssh.authorizedKeys.keys or [ ];
              allow = cfg.services.openssh.settings.AllowUsers or [ ];
              fw = cfg.networking.firewall.extraCommands or "";
              # 防火墙脚本里出现的每个 CIDR 字面量；只允许家庭网段和 EasyTier 网段。
              tokens = lib.splitString " "
                (builtins.replaceStrings [ "\n" "\t" "\"" ";" ] [ " " " " "" "" ] fw);
              cidrs = builtins.filter
                (t: builtins.match "[0-9]+[.][0-9]+[.][0-9]+[.][0-9]+/[0-9]+" t != null)
                tokens;
            in
            lib.all (k: lib.hasPrefix ''from="10.144.144.*"'' k) keys
            && builtins.elem "hermes@10.144.144.*" allow
            && lib.all (n: n == "10.144.144.0/24" || n == "192.168.1.0/24") cidrs;
          msg = "hermes key pattern, sshd AllowUsers and the HAO_OFFLINE firewall must all use 10.144.144.0/24";
        }
        {
          # gtk2 在 nixpkgs 是 broken；lutris 的 fhsenv 仍依赖它，必须放行才能求值。
          id = "${name}:gtk2-broken-allowed-for-lutris";
          ok = (cfg.nixpkgs.config.problems.handlers."gtk+".broken or "") == "warn";
          msg = "gtk2 must stay allowed as broken while lutris' fhsenv depends on it";
        }
        {
          id = "${name}:prune-protects-current-and-trims-hm";
          ok = lib.hasInfix "home-manager" pruneScript
            && lib.hasInfix "Keeping current generation" pruneScript;
          msg = "nixos-generation-prune must skip the current generation and trim Home Manager generations";
        }
        {
          # path: 模式求值会把仓库内的 secrets/ 复制进全员可读的 store。
          id = "${name}:secrets-staging-outside-repo";
          ok = builtins.any (a: lib.hasInfix "当前以 path: 模式求值" a.message) cfg.assertions
            && !(lib.hasInfix ''SECRETS_DIR="$REPO_ROOT/secrets"'' (builtins.readFile ../scripts/setup.sh))
            && !(lib.hasInfix ''SOURCE_DIR="$REPO_ROOT/secrets"'' (builtins.readFile ../scripts/install-secrets.sh))
            && lib.hasInfix "/hao-secrets}" (builtins.readFile ../scripts/setup.sh)
            && lib.hasInfix "/hao-secrets}" (builtins.readFile ../scripts/install-secrets.sh);
          msg = "Secrets staging must live outside the repository (~/.config/hao-secrets), with a path:-mode guard";
        }
        {
          id = "${name}:kernel-hardening-and-ssh-allowlist";
          ok = (cfg.boot.kernel.sysctl."kernel.kptr_restrict" or 0) >= 1
            && (cfg.boot.kernel.sysctl."kernel.dmesg_restrict" or 0) == 1
            && (cfg.boot.kernel.sysctl."net.ipv4.conf.all.accept_redirects" or 1) == 0
            && lib.all
            (u: u == myvars.username || u == "hermes@10.144.144.*")
            (cfg.services.openssh.settings.AllowUsers or [ "*" ]);
          msg = "Kernel hardening sysctls and SSH AllowUsers (admin + intranet-only hermes) must stay in place";
        }
        {
          id = "${name}:journald-bounded";
          ok = (cfg.services.journald.settings.Journal.SystemMaxUse or null) != null
            && (cfg.services.journald.settings.Journal.MaxRetentionSec or null) != null;
          msg = "journald must have explicit SystemMaxUse and MaxRetentionSec";
        }
        {
          id = "${name}:ssh-publickey-only-and-rate-limited";
          ok = (cfg.services.openssh.settings.AuthenticationMethods or "") == "publickey"
            && (cfg.services.openssh.settings.MaxAuthTries or 6) <= 3
            && !(cfg.services.openssh.settings.X11Forwarding or true);
          msg = "SSH must be publickey-only with MaxAuthTries <= 3 and no X11 forwarding";
        }
        {
          # 共享桌面模块里的可选服务只能是 mkDefault，主机层不应再需要 mkForce。
          id = "${name}:no-mkforce-for-optional-desktop-services";
          ok = !(lib.hasInfix "mkForce" (builtins.readFile (../hosts + "/${name}/default.nix")))
            || !(builtins.any (o: lib.hasInfix o (builtins.readFile (../hosts + "/${name}/default.nix")))
            [ "bluetooth.enable = lib.mkForce" "printing.enable = lib.mkForce" "fwupd.enable = lib.mkForce" "modemmanager.enable = lib.mkForce" ]);
          msg = "Optional desktop services must be overridable without lib.mkForce";
        }
        {
          id = "${name}:zram-vm-tuning";
          ok = (cfg.boot.kernel.sysctl."vm.swappiness" or 60) > 100
            && (cfg.boot.kernel.sysctl."vm.page-cluster" or 3) == 0;
          msg = "zram hosts need vm.swappiness > 100 and vm.page-cluster = 0";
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
  penpotText = builtins.readFile ../hosts/HAO_WSL/services/penpot.nix;

  specificChecks = [
    {
      # WLR_DRM_DEVICES 以冒号分隔；by-path 名称自带冒号会让 greeter 打不开任何
      # GPU（2026-12 修复的回归）。核显改用 udev 别名 /dev/dri/igpu + 包装脚本。
      id = "HAO_OFFLINE:greeter-pinned-to-igpu-alias";
      ok = !(laptop.systemd.services.greetd.environment ? WLR_DRM_DEVICES)
        && lib.hasInfix ''KERNELS=="0000:00:02.0"'' laptop.services.udev.extraRules
        && lib.hasInfix ''SYMLINK+="dri/igpu"'' laptop.services.udev.extraRules
        && lib.hasInfix "noctalia-greeter-session-igpu" laptop.services.greetd.settings.default_session.command
        # 不能让 greetd 等 .device 单元：别名失效时会黑屏 90 秒
        && !(builtins.any (u: lib.hasPrefix "dev-dri-" u) (laptop.systemd.services.greetd.after or [ ]))
        && !(builtins.any (u: lib.hasPrefix "dev-dri-" u) (laptop.systemd.services.greetd.wants or [ ]));
      msg = "HAO_OFFLINE greeter must pin the iGPU via the colon-free /dev/dri/igpu udev alias";
    }
    {
      # 5900（VNC，明文）只允许经 EasyTier 隧道访问，不对局域网开放。
      id = "HAO_OFFLINE:vnc-only-over-easytier";
      ok = !(lib.hasInfix "9001 5900" laptop.networking.firewall.extraCommands)
        && lib.hasInfix "-s 10.144.144.0/24 --dport 5900" laptop.networking.firewall.extraCommands
        && !(lib.hasInfix "192.168.1.0/24 --dport 5900" laptop.networking.firewall.extraCommands);
      msg = "HAO_OFFLINE must expose wayvnc 5900 only to the EasyTier subnet";
    }
    {
      id = "HAO_OFFLINE:igpu-early-kms";
      ok = builtins.elem "i915" laptop.boot.initrd.kernelModules
        && !(builtins.any (m: lib.hasPrefix "nvidia" m) laptop.boot.initrd.kernelModules);
      msg = "HAO_OFFLINE loads i915 in initrd (early KMS) and keeps NVIDIA modules out of the 512 MB ESP";
    }
    {
      id = "HAO_OFFLINE:igpu-vaapi-ihd";
      ok = builtins.elem pkgs.intel-media-driver laptop.hardware.graphics.extraPackages
        && (laptop.environment.sessionVariables.LIBVA_DRIVER_NAME or "") == "iHD";
      msg = "HAO_OFFLINE UHD 630 needs intel-media-driver with LIBVA_DRIVER_NAME=iHD for hardware video decode";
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
      id = "HAO_DESKTOP:nvidia-production-branch-and-niri-vram-profile";
      ok = desktop.hardware.nvidia.branch == "production"
        && desktop.environment.etc ? "nvidia/nvidia-application-profiles-rc.d/50-limit-free-buffer-pool-in-wayland-compositors.json";
      msg = "HAO_DESKTOP must pin the production NVIDIA branch and limit niri's free buffer pool";
    }
    {
      # 32 GB 内存 / 20 线程：不能让 Nix 开 20×20 的并发。
      id = "HAO_DESKTOP:bounded-build-parallelism-for-32g";
      ok = builtins.isInt desktop.nix.settings.max-jobs
        && desktop.nix.settings.cores > 0
        && desktop.nix.settings.max-jobs * desktop.nix.settings.cores <= 32;
      msg = "HAO_DESKTOP has 32 GB RAM / 20 threads; max-jobs x cores must stay <= 32";
    }
    {
      id = "HAO_DESKTOP:sn770-apst-and-raptor-lake-guards";
      ok = builtins.elem "nvme_core.default_ps_max_latency_us=0" desktop.boot.kernelParams
        && (desktop.boot.kernel.sysctl."kernel.split_lock_mitigate" or 1) == 0
        && desktop.systemd.services ? raptor-lake-microcode-check;
      msg = "HAO_DESKTOP must keep SN770 APST off, split-lock penalty off and the 0x12F microcode check";
    }
    {
      # 保留显存时转存文件不能落在 8G 的 /tmp tmpfs 上（12 GB 显存装不下）。
      id = "HAO_DESKTOP:nvidia-suspend-vram-dump-on-disk";
      ok = !desktop.hardware.nvidia.powerManagement.enable
        || lib.hasInfix "NVreg_TemporaryFilePath=/var/tmp" desktop.boot.extraModprobeConfig;
      msg = "HAO_DESKTOP preserves VRAM on suspend; NVreg_TemporaryFilePath must point to disk (/var/tmp), not tmpfs /tmp";
    }
    {
      id = "repo:no-stray-files-in-root";
      ok = lib.all (n: builtins.match "[A-Za-z0-9._-]+" n != null)
        (builtins.attrNames (builtins.readDir repoRoot));
      msg = "Repository root contains a file with shell metacharacters (accidental redirect?)";
    }
    {
      # 13600KF 无核显，硬解只能走 nvidia-vaapi-driver（NVDEC）。
      id = "HAO_DESKTOP:nvidia-vaapi-hwdec";
      ok = builtins.elem pkgs.nvidia-vaapi-driver desktop.hardware.graphics.extraPackages
        && (desktop.environment.sessionVariables.LIBVA_DRIVER_NAME or "") == "nvidia"
        && (desktop.environment.sessionVariables.NVD_BACKEND or "") == "direct";
      msg = "HAO_DESKTOP must enable nvidia-vaapi-driver with LIBVA_DRIVER_NAME=nvidia and NVD_BACKEND=direct";
    }
    {
      # 9462 的 iwlwifi/iwlmvm 模块参数只对笔记本有意义，不能留在全局桌面模块里。
      id = "HAO_OFFLINE:iwlwifi-modprobe-scoped-to-laptop";
      ok =
        lib.hasInfix "options iwlwifi power_save=0 uapsd_disable=3" (laptop.boot.extraModprobeConfig or "")
        && lib.hasInfix "options iwlmvm power_scheme=1" (laptop.boot.extraModprobeConfig or "")
        && !(lib.hasInfix "iwlwifi" (desktop.boot.extraModprobeConfig or ""))
        && !(lib.hasInfix "iwlmvm" (desktop.boot.extraModprobeConfig or ""));
      msg = "iwlwifi/iwlmvm modprobe options must live in hosts/HAO_OFFLINE only, not the shared desktop module";
    }
    {
      # 旧笔记本 /boot 仍是 512M，保留代数必须收紧（core.nix lib.mkDefault 5）。
      id = "boot:systemd-boot-configuration-limit-5";
      ok = (laptop.boot.loader.systemd-boot.configurationLimit or 99) <= 5
        && (desktop.boot.loader.systemd-boot.configurationLimit or 99) <= 5;
      msg = "systemd-boot configurationLimit must be <= 5 generations on both desktops";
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
    {
      # 容器镜像必须按摘要或固定版本标签拉取；任何容器都不能拿到 docker.sock。
      id = "HAO_WSL:containers-pinned-and-no-docker-sock";
      ok =
        let
          ctrs = builtins.attrValues wsl.virtualisation.oci-containers.containers;
          # 允许：带 @sha256 摘要，或以完整三段版本号结尾（如 penpot 的 :2.17.1）
          pinnedImg = img: lib.hasInfix "@sha256:" img
            || builtins.match ".*:[0-9]+[.][0-9]+[.][0-9]+$" img != null;
        in
        lib.all (c: pinnedImg c.image) ctrs
        && lib.all (c: lib.all (v: !(lib.hasInfix "docker.sock" v)) (c.volumes or [ ])) ctrs
        && wsl.virtualisation.docker.autoPrune.enable
        && (wsl.virtualisation.docker.daemon.settings.log-opts.max-size or null) != null;
      msg = "HAO_WSL containers must be digest/version-pinned (no :latest or bare major tags), never mount docker.sock, and Docker needs log limits + autoPrune";
    }
    {
      # mailcatcher 无认证展示所有外发邮件（含密码重置链接），只能本机访问。
      id = "HAO_WSL:mailcatcher-loopback-only";
      ok = wsl.virtualisation.oci-containers.containers.penpot-mailcatch.ports == [ "127.0.0.1:1080:1080" ]
        && !(builtins.elem 1080 wsl.networking.firewall.allowedTCPPorts)
        && (wsl.services.journald.settings.Journal.MaxRetentionSec or null) != null;
      msg = "HAO_WSL mailcatcher must bind 127.0.0.1 only (no firewall opening) and journald must be bounded";
    }
    {
      # WSL 不导入 base/desktop，base/nix.nix 的容量回收不生效，必须自己开 GC。
      id = "HAO_WSL:nix-gc-enabled";
      ok = (wsl.nix.gc.automatic or false) && (wsl.nix.gc.dates or [ ]) != [ ];
      msg = "HAO_WSL must enable its own nix.gc (it does not import base/desktop modules)";
    }
    {
      id = "HAO_WSL:hindsight-env-check-and-sandbox";
      ok = lib.all
        (svc:
          let sc = wsl.systemd.services.${svc}.serviceConfig;
          in (sc.NoNewPrivileges or false) && (sc.PrivateTmp or false)
            && lib.hasInfix "hindsight-check-env" (toString (sc.ExecStartPre or "")))
        [ "hindsight" "hindsight-cp" ];
      msg = "Hindsight services must verify the env file is root:root 0600 and run sandboxed";
    }
    {
      id = "HAO_WSL:penpot-no-hardcoded-lan-ips-and-secret-perms";
      ok = !(lib.hasInfix "10.144.144.3" penpotText)
        && !(lib.hasInfix "10.144.144.7" penpotText)
        && lib.hasInfix "600" penpotText;
      msg = "HAO_WSL penpot.nix must not hardcode LAN IPs and must enforce 600 secret permissions";
    }
  ];

  # 作用域隔离：仓库内对这些「单机硬件」选项的定义只能出现在 hosts/<本机>/ 下。
  # nixpkgs 自身模块的定义（如 nvidia 模块追加的 kernelParams）不在仓库里，不受约束。
  hostScopedOptions = [
    [ "boot" "kernelPackages" ]
    [ "boot" "kernelParams" ]
    [ "boot" "extraModprobeConfig" ]
    [ "boot" "initrd" "availableKernelModules" ]
    [ "boot" "initrd" "kernelModules" ]
    [ "boot" "extraModulePackages" ]
    [ "hardware" "nvidia" "open" ]
    [ "hardware" "nvidia" "branch" ]
    [ "hardware" "nvidia" "prime" "offload" "enable" ]
    [ "hardware" "graphics" "extraPackages" ]
    [ "hardware" "cpu" "intel" "updateMicrocode" ]
    [ "services" "xserver" "videoDrivers" ]
    [ "fileSystems" ]
  ];
  repoPrefix = toString repoRoot + "/";
  scopeChecks = lib.concatMap
    (name:
      let opts = allHosts.${name}.options;
      in map
        (path:
          let
            defs = (lib.getAttrFromPath path opts).definitionsWithLocations;
            repoFiles = map (d: toString d.file)
              (builtins.filter (d: lib.hasPrefix repoPrefix (toString d.file)) defs);
            hostDir = "${repoPrefix}hosts/${name}";
            # hosts/<name>/default.nix 以目录路径记录（无结尾斜杠），需单独放行。
            leaks = builtins.filter (f: f != hostDir && !(lib.hasPrefix "${hostDir}/" f)) repoFiles;
          in
          {
            id = "${name}:host-scoped:${lib.concatStringsSep "." path}";
            ok = leaks == [ ];
            msg = "${lib.concatStringsSep "." path} is hardware-specific but defined outside hosts/${name}/: ${builtins.toJSON (map (lib.removePrefix repoPrefix) leaks)}";
          })
        hostScopedOptions)
    # HAO_WSL 无物理硬件；且其 hardware.nvidia.open 默认值依赖未设置的驱动包，求值会失败。
    desktopHostNames;

  allChecks = repoChecks ++ perHostChecks ++ persistentChecks ++ desktopChecks ++ specificChecks ++ scopeChecks;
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
