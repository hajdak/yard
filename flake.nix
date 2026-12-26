{
  description = "Yard: everything the image is made of, and what building it takes";

  # The same in every project, as the image is. The image package's store
  # path has the image's hash (see docs/architecture.md).
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { nixpkgs, ... }:
    let
      forAllSystems = nixpkgs.lib.genAttrs [
        "aarch64-linux"
        "x86_64-linux"
      ];
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};

          # Libraries for programs built outside Nix, which nix-ld loads them
          # with (NIX_LD_LIBRARY_PATH): libstdc++ for C++ binaries, such as
          # native npm modules and editor servers, and OpenSSL, the library
          # prebuilt binaries miss most often, already in the image for curl,
          # OpenSSH and git. ld.so is glibc's loader
          # (NIX_LD). Laid out as NixOS's programs.nix-ld does.
          nixLdLibraries = pkgs.buildEnv {
            name = "yard-nix-ld-libraries";
            paths = map pkgs.lib.getLib (
              with pkgs;
              [
                stdenv.cc.cc
                zlib
                openssl
              ]
            );
            pathsToLink = [ "/lib" ];
            extraPrefix = "/share/nix-ld";
            ignoreCollisions = true;
            postBuild = ''
              ln -s ${pkgs.stdenv.cc.bintools.dynamicLinker} $out/share/nix-ld/lib/ld.so
            '';
          };
        in
        {
          # Nix, statically linked, so it runs from /yard/bin, outside /nix,
          # which a volume hides: it copies the image package into that /nix
          # at every start. Also the Nix the yard scripts use.
          nix = pkgs.nixStatic;

          # Everything else the image is made of, on top of an empty one: Nu
          # for the yard scripts and the login shell, the tools of the
          # container, and the base layout `yard-image provision` links into /
          # (bash for /bin/sh, env for /usr/bin/env, CA certificates, nix-ld as
          # the standard loader, so binaries built for other distributions
          # run). SDKs, and Podman for a project that runs containers, are in
          # the project profile.
          yard-image = pkgs.buildEnv {
            name = "yard-image";
            paths = with pkgs; [
              nushell
              cacert
              iana-etc # /etc/services and /etc/protocols
              tzdata # /usr/share/zoneinfo, for TZ; without TZ, UTC
              nix-ld
              nixLdLibraries

              bashInteractive
              coreutils
              findutils
              diffutils
              gnugrep
              gnused
              gnutar
              gzip
              xz
              less
              which
              # Terminal descriptions (TERMINFO_DIRS) for programs that draw on
              # the screen, such as less and top: ncurses' own, and Ghostty's
              # (xterm-ghostty), which ncurses may lack. Only its terminfo
              # output, not the application.
              ncurses
              ghostty.terminfo
              gawk # awk, which many scripts and installers assume
              procps # ps, kill, top, free
              curl
              unzip
              gitMinimal # Without Perl, Python, docs and send-email/svn/p4
              openssh

              # Each workspace's environment, with yard's configuration in
              # /yard/direnv (see docs/architecture.md).
              direnv
              # nix-direnv uses the Nix on PATH, /yard/bin/nix. Its fallback,
              # for when there's none, runs the same one, instead of nixpkgs'
              # own Nix, which would add about 94 MB to the image.
              (nix-direnv.override {
                nix = writeShellScriptBin "nix" ''exec /yard/bin/nix "$@"'';
              })
            ];
          };
        }
      );

      # To work on yard itself (.envrc), what `build` needs: Nu, the same as the
      # image's, Podman, the host's in a yard, and Git. The image package doesn't
      # depend on it. Without a C compiler, as nothing here needs one.
      devShells = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.mkShellNoCC {
            packages = with pkgs; [
              nushell
              podman
              gitMinimal
            ];
          };
        }
      );
    };
}
