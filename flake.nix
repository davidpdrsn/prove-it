{
  description = "Prove It: an inbox where AI agents send you things to review";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs =
    { nixpkgs, ... }:
    let
      systems = [
        "aarch64-darwin"
        "x86_64-darwin"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      devShells = forAllSystems (pkgs: {
        # The Swift compiler comes from Xcode or the Command Line Tools, not Nix.
        # Nixpkgs' Swift is older and can't build SwiftUI apps against the
        # current macOS SDK. mkShellNoCC keeps Nix's clang and SDK out of the
        # environment so `xcrun swift` sees the system toolchain.
        default = pkgs.mkShellNoCC {
          packages = [
            pkgs.just
            pkgs.swiftformat
            pkgs.jq
            pkgs.ffmpeg # For making test videos.
          ];
          shellHook = ''
            unset SDKROOT DEVELOPER_DIR
            if ! /usr/bin/xcrun --find swift >/dev/null 2>&1; then
              echo "warning: no Swift toolchain found. Install the Command Line Tools: xcode-select --install" >&2
            fi
          '';
        };
      });

      formatter = forAllSystems (pkgs: pkgs.nixfmt);
    };
}
