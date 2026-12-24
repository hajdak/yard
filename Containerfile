# Only a Nix to download with: none of this image's store ends up in the yard
# image. It gets the nix and image packages of flake.nix (nixpkgs as pinned by
# flake.lock). By its version, so a new Nix doesn't change the build by itself.
FROM docker.io/nixos/nix:2.36.1 AS bootstrap

ENV NIX_CONFIG="experimental-features = nix-command flakes"
# Into /out/yard, so the image's /yard gets the files the build used. Nix
# fails on a lock out of date with flake.nix (--no-update-lock-file) instead of
# writing a new one into the image.
COPY flake.nix flake.lock /out/yard/

# Nix, statically linked, into /yard/bin: one file, outside /nix. Only from
# the binary cache (--max-jobs 0): Hydra builds nixStatic, but a nixpkgs
# revision it failed for would build it here, with a whole musl toolchain.
RUN nix=$(nix build --max-jobs 0 --no-update-lock-file --no-link \
        --print-out-paths 'path:/out/yard#nix^out') \
    || { echo 'No nixStatic. If the error above says it would have to be built, it is not in the binary cache for this nixpkgs: wait for the next nixos-unstable, or pin flake.lock back.' >&2; exit 1; } \
    && mkdir -p /out/yard/bin \
    && cp -L "$nix/bin/nix" /out/yard/bin/ \
    && cp -P "$nix"/bin/nix-* /out/yard/bin/

# The image package's closure, copied by that Nix into a separate store, so
# what building it needed stays in this stage. /yard/packages/image links to
# it: its store path has the image's hash. Its root, in the project's
# directory in /nix/var/nix/profiles/yard, is made at every start, by
# `yard-start entrypoint`.
#
# /yard/nix is the same store again, as hardlinks, so it takes no space: the
# source the entrypoint copies the image package from into a /nix volume,
# which hides the image's own /nix.
RUN image=$(nix build --no-update-lock-file --no-link \
        --print-out-paths path:/out/yard#image) \
    && /out/yard/bin/nix copy --no-check-sigs --to /out/root "$image" \
    && mkdir -p /out/root/yard \
    && cp -al /out/root/nix /out/root/yard/nix \
    && mkdir /out/yard/packages \
    && ln -s "$image" /out/yard/packages/image

# The yard image, the same for every project, on an empty one: everything in
# it comes from the image package, /yard/packages/image. The project is named
# when the container starts, by its environment (see yard-start):
# YARD_PROJECT_NAME, YARD_PROJECT_REPO and YARD_DOTFILES_REPO.
FROM scratch AS image

# Nix's cache (evaluation results, cache lookups, downloaded flake sources) is
# kept with the store it refers to, in the /nix volume, not in the home one.
ENV NIX_CACHE_HOME=/nix/cache
# A link into the image package, made by `yard-image provision`.
ENV SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
# Programs built outside Nix: nix-ld, linked as the standard loader, runs them
# with glibc and these libraries from the image package.
ENV NIX_LD=/yard/packages/image/share/nix-ld/lib/ld.so
ENV NIX_LD_LIBRARY_PATH=/yard/packages/image/share/nix-ld/lib
# UTF-8 without a locale package: glibc has C.UTF-8 built in.
ENV LANG=C.UTF-8
# Terminal descriptions, including those of newer terminals (see flake.nix).
ENV TERMINFO_DIRS=/yard/packages/image/share/terminfo
# direnv's configuration: nix-direnv, roots under /nix and ~/work trusted (see
# src/direnv/).
ENV DIRENV_CONFIG=/yard/direnv

# Everything yard adds is in /yard (see docs/architecture.md): in
# /yard/packages, links to the project's profiles, which `yard-start` makes,
# and to the image package, and in /yard/bin, Nix and the yard scripts. Then
# /usr/bin and /bin, with only the links `yard-image provision` makes into the
# image package. Each line goes in front: project first, so its pinned SDKs are
# the ones CI has too, then user, then ~/.local/bin, so nothing installed there
# outside Nix hides a profile's tool.
ENV PATH=/usr/bin:/bin
ENV PATH=/yard/bin:$PATH
ENV PATH=/yard/packages/image/bin:$PATH
ENV PATH=/home/dev/.local/bin:$PATH
ENV PATH=/yard/packages/user/bin:$PATH
ENV PATH=/yard/packages/project/bin:$PATH

# /nix and /yard/nix, in one layer, so their hardlinks stay. Nix runs
# single-user as dev, without a daemon and without root, so dev owns them.
# Nothing may change the owner of store paths later: that would copy them into
# another layer. Numeric, as the dev user doesn't exist before provision.
COPY --from=bootstrap --chown=1000:1000 /out/root /

# Nix, /yard/packages/image, and the flake it's built from.
COPY --from=bootstrap /out/yard /yard

# The base layout, dev and the configuration, as root. No shell before it, so
# in exec form. YARD_VERSION is the image's version, such as 1.2.3, which
# the release workflow passes; dev for a local build. Declared here, so a new
# version reruns only this and what follows, not the image package's layers.
COPY --chmod=644 src/yard-paths.nu /yard/bin/
COPY --chmod=755 src/yard-image /yard/bin/
ARG YARD_VERSION=dev
RUN ["yard-image", "provision"]
# Setup of interactive Nu sessions: the container's environment, from
# /etc/environment, each workspace's, with direnv, and the welcome, with yard's
# icon.
COPY src/icon.png /yard/
COPY src/yard-shell.nu /usr/share/nushell/vendor/autoload/
# direnv's configuration (DIRENV_CONFIG).
COPY src/direnv/ /yard/direnv/
USER dev
WORKDIR /home/dev

# Last, as they change most often.
COPY --chmod=644 src/yard.nu /yard/bin/
COPY --chmod=755 src/yard src/yard-start /yard/bin/
# Copies what a /nix volume lacks of the image package from /yard/nix, which
# takes a moment if it has it all, and runs `yard-start entrypoint` with it.
# Exec form, without a shell: there's none before the copy. Only for this copy,
# /yard/nix is the only source, and unsigned paths are accepted from it.
ENTRYPOINT ["/yard/bin/nix", "shell", \
    "--option", "substituters", "local?root=/yard", \
    "--option", "require-sigs", "false", \
    "/yard/packages/image", "--command", "yard-start", "entrypoint"]
CMD ["yard-start", "command"]
