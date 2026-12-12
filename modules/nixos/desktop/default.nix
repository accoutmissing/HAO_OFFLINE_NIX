{ mylib, ... }:
{
  # 自动导入本目录下所有 .nix 与子目录：不要在这里放非模块文件
  imports = mylib.scanPaths ./.;
}
