{ config, lib, pkgs, inputs, myvars, ... }:
let
  inherit (lib) mkEnableOption mkIf removePrefix;
  cfg = config.modules.desktop.ai-agent;

  scriptBody = path: removePrefix "#!/usr/bin/env bash\n" (builtins.readFile path);

  # 与 noctalia.nix 统一写法：先取 system，再引用 flake 的包
  system = pkgs.stdenv.hostPlatform.system;

  # V5 包：给 OSD 提示与动作绑定用
  noctaliaPkg = inputs.noctalia.packages.${system}.default;

  # omp 来自 oh-my-pi flake 的源码构建（flake.lock 固定版本）
  omp = inputs.oh-my-pi.packages.${system}.omp;

  haoAgent = pkgs.writeShellApplication {
    name = "hao-agent";
    runtimeInputs = [
      omp
      pkgs.codex
      pkgs.coreutils
      pkgs.fuzzel
      pkgs.opencode
    ];
    text = scriptBody ../../../scripts/hao-agent.sh;
  };

  haoAgentToggle = pkgs.writeShellApplication {
    name = "hao-agent-toggle";
    runtimeInputs = with pkgs; [
      haoAgent
      jq
      kitty
      niri
      tmux
    ];
    text = scriptBody ../../../scripts/hao-agent-toggle.sh;
  };

  haoAgentStatus = pkgs.writeShellApplication {
    name = "hao-agent-status";
    runtimeInputs = with pkgs; [
      haoAgent
      jq
      niri
    ];
    text = scriptBody ../../../scripts/hao-agent-status;
  };

  # 只切换默认 Agent，不启动（`hao-agent --pick` 会直接 exec 启动，不能挂按钮）
  haoAgentPickDefault = pkgs.writeShellApplication {
    name = "hao-agent-pick-default";
    runtimeInputs = with pkgs; [
      haoAgent
      fuzzel
      noctaliaPkg
    ];
    text = ''
      set -euo pipefail
      sel="$(hao-agent --list | fuzzel --dmenu --prompt='默认 AI Agent > ')" || exit 0
      [[ -n ''${sel} ]] || exit 0
      hao-agent --set "''${sel}"
      noctalia msg osd-show robot "''${sel}" || true
    '';
  };
in
{
  options.modules.desktop.ai-agent.enable =
    mkEnableOption "原生 AI Agent 入口（Codex、OpenCode、OMP）";

  config = mkIf cfg.enable {
    environment.systemPackages = [
      haoAgent
      haoAgentToggle
      haoAgentStatus
      haoAgentPickDefault
      omp
      pkgs.codex
      pkgs.opencode
    ];

    home-manager.users.${myvars.username} = {
      # 默认 Agent 指针仅在缺失时播种（dst），保留 `hao-agent --set` 的运行时切换能力
      home.activation.haoAgentDefault = ''
        if [ ! -e "$HOME/.config/hao-ai/default-agent" ]; then
          ${pkgs.coreutils}/bin/install -d -m 700 "$HOME/.config/hao-ai"
          printf 'dst\n' > "$HOME/.config/hao-ai/default-agent"
          ${pkgs.coreutils}/bin/chmod 600 "$HOME/.config/hao-ai/default-agent"
        fi
      '';

      programs.zsh.shellAliases = {
        ai = "hao-agent";
        ai-pick = "hao-agent --pick";
      };

      xdg.desktopEntries.hao-ai = {
        name = "HAO AI";
        genericName = "AI 编程助手";
        comment = "选择并启动本机 AI Agent";
        exec = "hao-agent-toggle";
        icon = "utilities-terminal";
        terminal = false;
        categories = [ "Development" ];
      };
    };
  };
}
