ARG YARD_IMMUTABLE=false

FROM docker.io/opensuse/tumbleweed:latest AS base

COPY packages.nuon /tmp/
RUN zypper --non-interactive install --no-recommends nushell \
    && nu -n -c 'zypper --non-interactive install --no-recommends \
        sudo git openssh-clients openssh-server podman docker-compose \
        ...(open /tmp/packages.nuon)' \
    && zypper clean --all \
    && rm /tmp/packages.nuon

ARG YARD_PROJECT_NAME
ARG YARD_PROJECT_REPO
ARG YARD_DOTFILES_REPO
ARG YARD_IMMUTABLE

ENV YARD_PROJECT_NAME=${YARD_PROJECT_NAME}
ENV YARD_PROJECT_REPO=${YARD_PROJECT_REPO}
ENV YARD_DOTFILES_REPO=${YARD_DOTFILES_REPO}
ENV YARD_IMMUTABLE=${YARD_IMMUTABLE}
ENV MISE_GLOBAL_CONFIG_FILE=/home/dev/work/${YARD_PROJECT_NAME}/mise.toml
ENV MISE_GLOBAL_CONFIG_ROOT=/home/dev/work/${YARD_PROJECT_NAME}
ENV MISE_IGNORED_CONFIG_PATHS=/home/dev/.config/mise
ENV CONTAINER_HOST=unix:///run/podman/podman.sock
ENV PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
ENV PATH="/home/dev/.local/share/mise/shims:${PATH}"
ENV PATH="/home/dev/.local/bin:${PATH}"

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
