{
  projectRootFile = "flake.nix";

  programs.nixpkgs-fmt.enable = true;
  programs.deadnix.enable = true;
  programs.statix.enable = true;

  programs.shellcheck.enable = true;
  programs.shfmt = {
    enable = true;
    # treefmt-nix 2026-11-18 (#561) 起不再注入默认值，显式固定以免回落到 TAB。
    indent_size = 2;
    simplify = true;
  };
}
