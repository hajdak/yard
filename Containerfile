# Only a Nix to download with: none of this image's store ends up in the yard
# image. It downloads the project flake's boot package (nixpkgs as pinned by
# flake.lock) and copies only its closure into a separate store in /out/nix, as
# the boot profile. boot's packages are also in base, so installing base
# reuses them.
FROM docker.io/nixos/nix:latest AS bootstrap

COPY flake.nix flake.lock /tmp/yard/
# nix copy --profile also registers the profile as a root under the path it
# wrote, /out/nix/…, which doesn't exist in the image. /usr/bin/env from boot
# lets the image run the yard scripts by their shebang from the start.
RUN nix --extra-experimental-features 'nix-command flakes' \
        copy --no-check-sigs --to /out \
        --profile /out/nix/var/nix/profiles/boot /tmp/yard#boot \
    && rm -r /out/nix/var/nix/gcroots/auto \
    && mkdir -p /out/usr/bin \
    && ln -s /nix/var/nix/profiles/boot/bin/env /out/usr/bin/env

FROM scratch

ARG YARD_PROJECT_NAME
ARG YARD_PROJECT_REPO
ARG YARD_DOTFILES_REPO
ARG YARD_MODE=dev

ENV YARD_PROJECT_NAME=${YARD_PROJECT_NAME}
ENV YARD_PROJECT_REPO=${YARD_PROJECT_REPO}
ENV YARD_DOTFILES_REPO=${YARD_DOTFILES_REPO}
ENV YARD_MODE=${YARD_MODE}
ENV CONTAINER_HOST=unix:///run/podman/podman.sock
ENV SSL_CERT_FILE=/nix/var/nix/profiles/boot/etc/ssl/certs/ca-bundle.crt
ENV NIX_SSL_CERT_FILE=${SSL_CERT_FILE}
# Nix's cache (evaluation results, cache lookups, downloaded flake sources) is
# kept with the store it refers to, in the /nix volume, not in the home one.
ENV NIX_CACHE_HOME=/nix/cache
ENV PATH="/home/dev/.local/bin:/nix/var/nix/profiles/tools/bin:/nix/var/nix/profiles/base/bin:/nix/var/nix/profiles/boot/bin:/usr/local/bin"

# Nix runs single-user as dev, without a daemon and without root, so dev owns
# /nix. Nothing may change the owner of store paths later: that would copy them
# into another layer. Numeric, as the dev user doesn't exist before setup.
COPY --from=bootstrap --chown=1000:1000 /out/nix /nix
COPY --from=bootstrap /out/usr /usr
COPY --chmod=755 .yard/yard-image /usr/local/bin/
RUN ["yard-image", "setup"]
USER dev
WORKDIR /home/dev/work/${YARD_PROJECT_NAME}
COPY --chown=dev:dev flake.nix flake.lock ./

# In ci mode, boot and base as their own layer, without old generations or
# the nixpkgs source. In dev mode nothing, as the profiles are installed into
# the /nix volume at container start.
RUN ["nu", "-n", "-c", "if $env.YARD_MODE == 'ci' { yard-image install --delete-old }"]

# Last, as it changes most often.
COPY --chmod=755 .yard/yard /usr/local/bin/
ENTRYPOINT ["yard", "entrypoint"]
CMD ["yard", "sshd"]
