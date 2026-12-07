{
  callPackage,
  fetchFromGitHub,
  libgbm,
  xwayland,
  # Forwarded so upstream's module can do `cfg.package.override { xwaylandSatellite = …; }`:
  # `.override` dispatches to this wrapper, not to upstream's function, so every
  # upstream argument that should stay overridable has to be declared here.
  xwaylandSatellite ? null,
}:

# ShojiWM is packaged entirely by upstream. This file only pins a commit of the
# MapoMagpie fork (which tracks bea4dev/ShojiWM main) and evaluates the fetched
# tree's own `nix/package.nix`, exactly like `packages.<system>.default` in
# ShojiWM's flake:
#
#   shojiwm = pkgs.callPackage ./nix/package.nix { inherit libgbm xwayland; };
#
# Everything inside that derivation — Cargo.lock, git-dep outputHashes (smithay
# fork, rustyscript, embedded xwayland-satellite), the rusty_v8 archive, the
# portal/session packaging — is owned upstream at the pinned revision, so the
# only local state is `rev`/`hash` below (see ./update.sh).
#
# ./nixos-module.nix is a verbatim copy of the same revision's
# `nix/nixos-module.nix` (the flake's `nixosModules.default`), refreshed by
# ./update.sh on every bump. It is imported by path from
# system/programs/system-ui.nix: importing it through `pkgs` is impossible
# because `pkgs` derives from config.nixpkgs.overlays, which recurses while the
# module list is being collected. Because the copy sits next to this file, the
# module's own `pkgs.callPackage ./package.nix` default resolves to this wrapper
# (verified to be the same derivation as `pkgs.shojiwm`).

let
  rev = "7c70e3ac3879afb155d8581df3cabc22cca76cd5";

  src = fetchFromGitHub {
    owner = "MapoMagpie";
    repo = "ShojiWM";
    inherit rev;
    hash = "sha256-t2q0XZN72WwdjnP2D1Iu/ppOWdTPuxFo8OvjLICyNjE=";
  };
in
callPackage (src + "/nix/package.nix") {
  inherit
    libgbm
    xwayland
    xwaylandSatellite
    ;
}
