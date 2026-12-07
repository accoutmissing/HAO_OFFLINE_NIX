{ pkgs, myvars, inputs, ... }:
let
  # 构建期预生成 Starship Zsh 初始化脚本，省去每次打开终端的两次子进程 fork
  starshipZshInit = pkgs.runCommand "starship-init.zsh" { } ''
    ${pkgs.starship}/bin/starship init zsh --print-full-init > "$out"
  '';
in
{
  imports = [ inputs.oh-my-pi.homeManagerModules.default ];

  home = {
    inherit (myvars) username;
    homeDirectory = "/home/${myvars.username}";
    stateVersion = "26.05";

    # 光标主题（niri 里用 cursor {} 指定同名主题）
    pointerCursor = {
      enable = true;
      name = "Bibata-Modern-Ice";
      package = pkgs.bibata-cursors;
      size = 24;
      gtk.enable = true;
      x11.enable = true;
    };
  };

  # 用户级包
  home.packages = with pkgs; [
    # 开发
    pnpm_11 # pnpm（显式锁定版本，避免 nixpkgs 别名变化）
    yarn # Yarn classic v1

    # 工具
    bat # cat 替代（zsh alias cat=bat）
    ripgrep # 下面 shellAliases 里的 grep=rg 需要它；桌面主机由 base 模块提供，
    # 但精简主机（如 HAO_WSL）不导入 base 模块，放在这里才能自洽
    lazygit
    delta # git diff 高亮
    gh # GitHub CLI
  ];

  # 终端 AI Agent（omp）
  programs.omp.enable = true;

  # Git 配置
  programs.git = {
    enable = true;
    settings = {
      user.name = myvars.userfullname;
      user.email = myvars.useremail;
      init.defaultBranch = "main";
      pull.rebase = true;
      push.autoSetupRemote = true;
    };
  };

  # Zsh 配置（纯 zsh，提示符由 starship 接管）
  programs.zsh = {
    enable = true;
    enableCompletion = true;
    # 每天仅完整 compaudit 一次，其余交互式启动直接走 compinit -C（省去 ~66% Zsh 启动耗时）
    completionInit = ''
      autoload -Uz compinit
      setopt extendedglob
      local -a _zcomp=(''${ZDOTDIR:-$HOME}/.zcompdump(#qN.mh-24))
      if (( ''${#_zcomp} )); then
        compinit -C
      else
        compinit
      fi
      unsetopt extendedglob
    '';
    autosuggestion.enable = true;
    syntaxHighlighting.enable = true;
    initContent = ''
      source ${starshipZshInit}
    '';
    shellAliases = {
      ll = "ls -lah";
      la = "ls -A";
      grep = "rg";
      cat = "bat";
    };
  };

  # Starship 提示符（由上方 starshipZshInit 静态 source，避免每次启动 eval 子进程）
  programs.starship = {
    enable = true;
    enableZshIntegration = false;
  };

  # 让 home-manager 不要管 NixOS 已经管的部分
  news.display = "silent";
}
