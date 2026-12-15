{ pkgs, myvars, inputs, ... }:
let
  # 构建期预生成，省去每次打开终端的子进程 fork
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

    # 须与 niri 的 cursor {} 同名
    pointerCursor = {
      enable = true;
      name = "Bibata-Modern-Ice";
      package = pkgs.bibata-cursors;
      size = 24;
      gtk.enable = true;
      x11.enable = true;
    };
  };

  home.packages = with pkgs; [
    pnpm_11 # 显式锁定版本，避免 nixpkgs 别名变化
    yarn

    bat
    ripgrep # alias grep=rg 需要；HAO_WSL 不导入 base 模块，须在此提供
    lazygit
    delta
    gh
  ];

  programs.omp.enable = true;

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

  # 由 starshipZshInit 静态 source
  programs.starship = {
    enable = true;
    enableZshIntegration = false;
  };

  news.display = "silent";
}
