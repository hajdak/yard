FROM docker.io/opensuse/tumbleweed:latest

COPY packages.nuon /tmp/
RUN zypper --non-interactive install --no-recommends nushell \
    && nu -n -c 'zypper --non-interactive install --no-recommends \
        sudo git openssh-clients openssh-server podman docker-compose \
        ...(open /tmp/packages.nuon)' \
    && zypper clean --all \
    && rm /tmp/packages.nuon
SHELL ["nu", "-n", "-c"]

ARG YARD_PROJECT_NAME
ARG YARD_PROJECT_REPO
ARG YARD_DOTFILES_REPO
ARG YARD_ENV=dev

ENV YARD_PROJECT_NAME=${YARD_PROJECT_NAME}
ENV YARD_PROJECT_REPO=${YARD_PROJECT_REPO}
ENV YARD_DOTFILES_REPO=${YARD_DOTFILES_REPO}
ENV YARD_ENV=${YARD_ENV}
# Two tool lists that both apply in every directory: mise.toml (system config)
# for the build, used by every environment, and mise.<env>.toml (global
# config) for one environment only, such as mise.dev.toml. A missing file adds
# no tools.
ENV MISE_SYSTEM_CONFIG_FILE=/home/dev/work/${YARD_PROJECT_NAME}/mise.toml
ENV MISE_GLOBAL_CONFIG_FILE=/home/dev/work/${YARD_PROJECT_NAME}/mise.${YARD_ENV}.toml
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
USER dev
# A CI image has its tools installed in the image; a dev one installs them
# into the home volume on first start (see yard init).
RUN if $env.YARD_ENV == 'ci' { yard-image install-tools }
# Copied after the install, so changes to the other environments' lists don't
# invalidate the layer with the tools.
COPY --chown=dev:dev mise*.toml mise*.lock /home/dev/work/${YARD_PROJECT_NAME}/

COPY --chmod=755 .yard/yard /usr/local/bin/
WORKDIR /home/dev/work/${YARD_PROJECT_NAME}
ENTRYPOINT ["yard", "entrypoint"]
CMD ["yard", "sshd"]
