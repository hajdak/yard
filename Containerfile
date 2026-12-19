# Only a Nix to download with: none of this image's store ends up in the yard
# image. It gets .yard's nix and image packages (nixpkgs as pinned by
# .yard/flake.lock).
FROM docker.io/nixos/nix:latest AS bootstrap

ENV NIX_CONFIG="experimental-features = nix-command flakes"
# Into /out/yard, so the image's /yard gets the files the build used. Nix
# fails on a lock out of date with flake.nix (--no-update-lock-file) instead of
# writing a new one into the image.
COPY .yard/flake.nix .yard/flake.lock /out/yard/

# Nix, statically linked, into /yard/bin: one file, outside /nix. Only from
# the binary cache (--max-jobs 0): Hydra builds nixStatic, but a nixpkgs
# revision it failed for would build it here, with a whole musl toolchain.
RUN nix=$(nix build --max-jobs 0 --no-update-lock-file --no-link --print-out-paths 'path:/out/yard#nix^out') \
    || { echo 'nixStatic is not in the binary cache for this nixpkgs: wait for the next nixos-unstable, or pin .yard/flake.lock back.' >&2; exit 1; } \
    && mkdir -p /out/yard/bin \
    && cp -L "$nix/bin/nix" /out/yard/bin/ \
    && cp -P "$nix"/bin/nix-* /out/yard/bin/

# The image package's closure, copied by that Nix into a separate store, so
# what building it needed stays in this stage. Its store path is the image's
# version, named by its hash: a root for it in /nix/var/nix/gcroots/yard keeps
# it in a /nix every project's yard shares, next to other images' versions,
# and /yard/image links the image to it.
#
# /yard/nix is the same store again, as hardlinks, so it takes no space: the
# source the entrypoint copies the image package from into a /nix volume,
# which hides the image's own /nix.
RUN image=$(nix build --no-update-lock-file --no-link --print-out-paths path:/out/yard#image) \
    && /out/yard/bin/nix copy --no-check-sigs --to /out/root "$image" \
    && version=$(basename "$image" | cut -c1-32) \
    && mkdir -p /out/root/nix/var/nix/gcroots/yard /out/root/yard \
    && ln -s "$image" "/out/root/nix/var/nix/gcroots/yard/$version" \
    && cp -al /out/root/nix /out/root/yard/nix \
    && ln -s "$image" /out/yard/image

# The yard image, the same for every project, on an empty one: everything in
# it comes from the image package, /yard/image. The project is named when the container
# starts, by its environment (see `yard init`): YARD_PROJECT_NAME,
# YARD_PROJECT_REPO and YARD_DOTFILES_REPO.
FROM scratch AS image

ENV CONTAINER_HOST=unix:///run/podman/podman.sock
# Nix's cache (evaluation results, cache lookups, downloaded flake sources) is
# kept with the store it refers to, in the /nix volume, not in the home one.
ENV NIX_CACHE_HOME=/nix/cache
# A link into the image package, made by `yard-image provision`.
ENV SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
# Programs built outside Nix: nix-ld, linked as the standard loader, runs them
# with glibc and these libraries from the image package.
ENV NIX_LD=/yard/image/share/nix-ld/lib/ld.so
ENV NIX_LD_LIBRARY_PATH=/yard/image/share/nix-ld/lib

# Everything yard adds is in /yard (see .yard/README.md): the project's
# profiles, through links `yard init` makes to them, the image package, Nix
# and the yard scripts. Then /usr/bin and /bin, with only the links `yard-image
# provision` makes into the image package. Each line goes in front: project
# first, so its pinned SDKs are the ones CI has too, then user, then
# ~/.local/bin, so nothing installed there outside Nix hides a profile's tool.
ENV PATH=/usr/bin:/bin
ENV PATH=/yard/bin:$PATH
ENV PATH=/yard/image/bin:$PATH
ENV PATH=/home/dev/.local/bin:$PATH
ENV PATH=/yard/profiles/user/bin:$PATH
ENV PATH=/yard/profiles/project/bin:$PATH

# /nix and /yard/nix, in one layer, so their hardlinks stay. Nix runs
# single-user as dev, without a daemon and without root, so dev owns them.
# Nothing may change the owner of store paths later: that would copy them into
# another layer. Numeric, as the dev user doesn't exist before provision.
COPY --from=bootstrap --chown=1000:1000 /out/root /

# Nix, /yard/image, and the flake it's built from.
COPY --from=bootstrap /out/yard /yard

# The base layout, dev and the configuration, as root. No shell before it, so
# in exec form.
COPY --chmod=755 .yard/yard-image /yard/bin/
RUN ["yard-image", "provision"]
USER dev
WORKDIR /home/dev

# Last, as it changes most often.
COPY --chmod=755 .yard/yard /yard/bin/
# Copies what a /nix volume lacks of the image package from /yard/nix, which
# takes a moment if it has it all, and runs `yard entrypoint` with it. Exec
# form, without a shell: there's none before the copy. Only for this copy,
# /yard/nix is the only source, and unsigned paths are accepted from it.
ENTRYPOINT ["/yard/bin/nix", "shell", \
    "--option", "substituters", "local?root=/yard", \
    "--option", "require-sigs", "false", \
    "/yard/image", "--command", "yard", "entrypoint"]
CMD ["yard", "sshd"]
