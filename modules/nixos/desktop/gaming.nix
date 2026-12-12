{ pkgs, config, lib, ... }:

let
  inherit (lib) mkEnableOption mkIf;
  cfg = config.modules.desktop.gaming;
in
{
  options.modules.desktop = {
    gaming = {
      enable = mkEnableOption "游戏套件（Steam, Lutris, 游戏优化）";
      ntsync.enable = (mkEnableOption "Wine/Proton 的 NTSYNC 内核同步支持") // {
        default = lib.versionAtLeast config.boot.kernelPackages.kernel.version "6.14";
      };
    };
  };

  config = mkIf cfg.enable {
    programs.steam = {
      enable = true;
      extraCompatPackages = [ pkgs.proton-ge-bin ];
      gamescopeSession.enable = true;
      protontricks.enable = true;
      extest.enable = true;
      fontPackages = with pkgs; [
        wqy_zenhei # Steam 中文界面
      ];
    };

    programs.gamemode.enable = true;

    # Wine 11 / GE-Proton 会自动使用 NTSYNC；保留开关便于按游戏对比
    boot.kernelModules = lib.optionals cfg.ntsync.enable [ "ntsync" ];
    services.udev.extraRules = lib.mkIf cfg.ntsync.enable ''
      KERNEL=="ntsync", SUBSYSTEM=="misc", GROUP="users", MODE="0660"
    '';

    # gtk2 已标记 broken（nixpkgs#410814），但 lutris 的 fhsenv 仍依赖它，否则整机拒绝求值。
    # 临时放行，lutris 迁到 gtk3 后删除。
    nixpkgs.config.problems.handlers."gtk+".broken = "warn";

    environment.systemPackages = with pkgs; [
      lutris
      heroic
      protonup-qt
      vkbasalt
      mangohud
      wineWow64Packages.stable
      winetricks
      protonplus
      umu-launcher
      moonlight-qt
    ];
  };
}
