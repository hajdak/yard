# Only a Nix to download with: none of this image's store ends up in the yard
# image. It downloads the project flake's static Nix (nixpkgs as pinned by
# flake.lock): a single binary, with nix-store, nix-env and the like as links
# to it. It needs nothing from /nix/store, so it runs whatever /nix holds. The
# package's bin/nix is itself a link into the store, so it's copied as the
# file it points to.
FROM docker.io/nixos/nix:latest AS bootstrap

COPY flake.nix flake.lock /tmp/yard/
RUN nix --extra-experimental-features 'nix-command flakes' \
        build --out-link /tmp/nix-static /tmp/yard#nix-static \
    && mkdir /out \
    && cp -P /tmp/nix-static/bin/* /out/ \
    && cp -L --remove-destination /tmp/nix-static/bin/nix /out/nix

# Wolfi gives the base layout: users, /etc, CA certificates and glibc at the
# standard paths, so binaries built for other distributions run, and Nu for
# the yard scripts and the login shell. Everything else comes from Nix. Pinned
# to the multi-architecture index digest; update it with the digest `latest`
# has now.
FROM cgr.dev/chainguard/wolfi-base@sha256:3a97cc2ccbb589a53d256882949da5ec51d043b5c832c8ceeea7e48c732a00ee

# libstdc++ for C++ binaries, such as native npm modules and editor servers.
RUN apk add --no-cache libstdc++ nushell
COPY --from=bootstrap /out/ /usr/local/bin/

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
ENV PATH=/nix/var/nix/profiles/${YARD_PROJECT_NAME}/project/bin:$PATH
ENV PATH=/nix/var/nix/profiles/${YARD_PROJECT_NAME}/user/bin:$PATH
ENV PATH=/home/dev/.local/bin:$PATH

COPY --chmod=755 .yard/yard-image /usr/local/bin/
RUN yard-image provision
USER dev
WORKDIR /home/dev/work/${YARD_PROJECT_NAME}
COPY --chown=dev:dev flake.nix flake.lock ./

# In ci mode, project baked in as its own layer (see `yard-image bake`). In
# dev mode nothing.
RUN yard-image bake

# Last, as it changes most often.
COPY --chmod=755 .yard/yard /usr/local/bin/
ENTRYPOINT ["yard", "entrypoint"]
CMD ["yard", "sshd"]
