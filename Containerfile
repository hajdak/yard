ARG YARD_IMMUTABLE=false

FROM docker.io/opensuse/tumbleweed:latest AS base

ARG YARD_PROJECT_NAME
ARG YARD_PROJECT_REPO
ARG YARD_DOTFILES_REPO

ENV YARD_PROJECT_NAME=${YARD_PROJECT_NAME}
ENV YARD_PROJECT_REPO=${YARD_PROJECT_REPO}
ENV YARD_DOTFILES_REPO=${YARD_DOTFILES_REPO}
ENV MISE_GLOBAL_CONFIG_FILE=/home/dev/work/${YARD_PROJECT_NAME}/mise.toml
ENV MISE_GLOBAL_CONFIG_ROOT=/home/dev/work/${YARD_PROJECT_NAME}
ENV MISE_IGNORED_CONFIG_PATHS=/home/dev/.config/mise
ENV CONTAINER_HOST=unix:///run/podman/podman.sock
ENV PATH="/home/dev/.local/bin:/home/dev/.local/share/mise/shims:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

# Nushell first, to read packages.nuon; then yard's own packages and the project's
# in one zypper run, so zypper resolves them together (separate runs can conflict).
COPY packages.nuon /tmp/
RUN zypper --non-interactive install --no-recommends nushell \
    && nu -n -c 'zypper --non-interactive install --no-recommends \
        sudo \
        git \
        openssh-clients \
        openssh-server \
        ...(open /tmp/packages.nuon)' \
    && zypper clean --all \
    && rm /tmp/packages.nuon

COPY --from=docker.io/jdxcode/mise:latest /usr/local/bin/mise /usr/local/bin/
COPY --chmod=755 .yard/yard-image /usr/local/bin/
RUN yard-image setup
COPY --chown=dev:dev mise.toml mise.lock /home/dev/work/${YARD_PROJECT_NAME}/

FROM base AS immutable-false

FROM base AS immutable-true
USER dev
RUN yard-image install-tools

FROM immutable-${YARD_IMMUTABLE}
COPY --chmod=755 .yard/yard /usr/local/bin/
USER dev
WORKDIR /home/dev/work/${YARD_PROJECT_NAME}
ENTRYPOINT ["yard", "entrypoint"]
CMD ["yard", "sshd"]
