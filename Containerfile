# Only a Nix to download with: none of this image's store ends up in the yard
# image. It builds .yard's image package, everything the image is made of
# (nixpkgs as pinned by .yard/flake.lock), and copies only its closure into a
# separate store in /out/nix.
#
# The package's store path is the image's version, named by its hash: a root
# for it in /nix/var/nix/gcroots/yard keeps it in a /nix every project's yard
# shares, next to other images' versions, and /yard/image links the image to
# it.
FROM docker.io/nixos/nix:latest AS bootstrap

ENV NIX_CONFIG="experimental-features = nix-command flakes"
COPY .yard/flake.nix .yard/flake.lock /tmp/yard/
RUN image=$(nix build --no-link --print-out-paths path:/tmp/yard#image) \
    && nix copy --no-check-sigs --to /out "$image" \
    && version=$(basename "$image" | cut -c1-32) \
    && mkdir -p /out/nix/var/nix/gcroots/yard /out/yard \
    && ln -s "$image" "/out/nix/var/nix/gcroots/yard/$version" \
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
# profiles, through links `yard init` makes to them, the image package, the
# yard scripts. Then /usr/bin and /bin, with only the links `yard-image
# provision` makes into the image package.
ENV PATH=/usr/bin:/bin
ENV PATH=/yard/bin:$PATH
ENV PATH=/yard/image/bin:$PATH
ENV PATH=/yard/profiles/project/bin:$PATH
ENV PATH=/yard/profiles/user/bin:$PATH
ENV PATH=/home/dev/.local/bin:$PATH

# Nix runs single-user as dev, without a daemon and without root, so dev owns
# /nix. Nothing may change the owner of store paths later: that would copy them
# into another layer. Numeric, as the dev user doesn't exist before provision.
# A /nix volume gets this image's version from the seed service (see
# compose.yaml).
COPY --from=bootstrap --chown=1000:1000 /out/nix /nix

# /yard/image, and the flake it's built from.
COPY --from=bootstrap /out/yard /yard
COPY .yard/flake.nix .yard/flake.lock /yard/

# The base layout, dev and the configuration, as root. No shell before it, so
# in exec form.
COPY --chmod=755 .yard/yard-image /yard/bin/
RUN ["yard-image", "provision"]
USER dev
WORKDIR /home/dev

# Last, as it changes most often.
COPY --chmod=755 .yard/yard /yard/bin/
ENTRYPOINT ["yard", "entrypoint"]
CMD ["yard", "sshd"]
