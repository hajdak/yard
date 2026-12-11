# Only a Nix to download with: none of this image's store ends up in the yard
# image. It downloads the project flake's boot package (nixpkgs as pinned by
# flake.lock) and copies only its closure into a separate store in /out/nix, as
# the boot profile. boot's packages are also in project, so installing project
# reuses them.
FROM docker.io/nixos/nix:latest AS bootstrap

ARG YARD_PROJECT_NAME

COPY flake.nix flake.lock /tmp/yard/
# nix copy --profile also registers the profile as a root under the path it
# wrote, /out/nix/…, which doesn't exist in the image.
RUN mkdir -p /out/nix/var/nix/profiles/${YARD_PROJECT_NAME} \
    && nix --extra-experimental-features 'nix-command flakes' \
        copy --no-check-sigs --to /out \
        --profile /out/nix/var/nix/profiles/${YARD_PROJECT_NAME}/boot /tmp/yard#boot \
    && rm -r /out/nix/var/nix/gcroots/auto

# Wolfi gives the base layout: users, /etc, CA certificates and glibc at the
# standard paths, so binaries built for other distributions run. Everything
# else comes from Nix. Pinned to the multi-architecture index digest; update
# it with the digest `latest` has now.
FROM cgr.dev/chainguard/wolfi-base@sha256:3a97cc2ccbb589a53d256882949da5ec51d043b5c832c8ceeea7e48c732a00ee

# For C++ binaries, such as native npm modules and editor servers.
RUN apk add --no-cache libstdc++

ARG YARD_PROJECT_NAME
ARG YARD_PROJECT_REPO
ARG YARD_DOTFILES_REPO
ARG YARD_MODE=dev

ENV YARD_PROJECT_NAME=${YARD_PROJECT_NAME}
ENV YARD_PROJECT_REPO=${YARD_PROJECT_REPO}
ENV YARD_DOTFILES_REPO=${YARD_DOTFILES_REPO}
ENV YARD_MODE=${YARD_MODE}
ENV CONTAINER_HOST=unix:///run/podman/podman.sock
# Nix's cache (evaluation results, cache lookups, downloaded flake sources) is
# kept with the store it refers to, in the /nix volume, not in the home one.
ENV NIX_CACHE_HOME=/nix/cache

# The project's profiles, in a directory of its own (see `profile-dir` in
# yard-image).
ENV PATH=/nix/var/nix/profiles/${YARD_PROJECT_NAME}/boot/bin:$PATH
ENV PATH=/nix/var/nix/profiles/${YARD_PROJECT_NAME}/project/bin:$PATH
ENV PATH=/nix/var/nix/profiles/${YARD_PROJECT_NAME}/user/bin:$PATH
ENV PATH=/home/dev/.local/bin:$PATH

# Nix runs single-user as dev, without a daemon and without root, so dev owns
# /nix. Nothing may change the owner of store paths later: that would copy them
# into another layer. Numeric, as the dev user doesn't exist before provision.
COPY --from=bootstrap --chown=1000:1000 /out/nix /nix
COPY --chmod=755 .yard/yard-image /usr/local/bin/
RUN yard-image provision
USER dev
WORKDIR /home/dev/work/${YARD_PROJECT_NAME}
COPY --chown=dev:dev flake.nix flake.lock ./

# In ci mode, boot and project baked in as their own layer (see `yard-image
# bake`). In dev mode nothing.
RUN yard-image bake

# Last, as it changes most often.
COPY --chmod=755 .yard/yard /usr/local/bin/
ENTRYPOINT ["yard", "entrypoint"]
CMD ["yard", "sshd"]
