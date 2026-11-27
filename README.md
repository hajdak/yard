# Yard

Yard is a development container for a project. One image, built from
`.yard/Containerfile`, serves both local development and CI.

Examples below use `<project>` for the project name (`name:` in the project's
`compose.yaml`) and `<port>` for the SSH port the project's `compose.yaml`
publishes.

## Use cases

### Long-running development container

The container is meant to stay up for days, not to be thrown away after each
task. Everything under `/home/dev` lives in the `<project>-yard` volume: the
project checkout, dotfiles, shell history and installed tools. Restarting or
rebuilding the container keeps all of it.

### SSH and Dev Container access

There are two ways to work in the same container:

- **SSH:** connect to `<port>` on `localhost` (see [SSH authentication to
  container](#ssh-authentication-to-container)). Agent forwarding makes your
  host's keys available inside.
- **Dev Container:** the project's `.devcontainer.json` points VS Code and other
  Dev Container clients at the `yard` service in `compose.yaml`.

### Quick tool updates

Tools such as coding agents release new versions often. They are installed with
[mise](https://mise.jdx.dev) from the project's `mise.toml` into the home
volume, not into the image. Updating them doesn't need an image rebuild, and
only tools whose version changed are downloaded:

```nu
mise upgrade  # install the latest versions and update mise.lock
```

Replaced versions are removed after a grace period, so old versions don't pile
up in the volume. The container also runs `yard install-tools` on every start,
which installs exactly what `mise.lock` says, for example after pulling a
lockfile someone else updated.

### One command to start everything

The whole setup is defined in the project's `compose.yaml`, so building and
starting it is a single command:

```nu
podman compose up -d --build
```

### Latest tool versions, pinned

`mise.toml` asks for the `latest` version of each tool, and `mise.lock` records
the exact versions and download URLs. Installs are locked, so every machine and
CI run gets the same versions. New versions arrive when you run `mise upgrade`
and commit the updated lockfile. It refreshes the entries for every platform in
the lockfile, not just the container's, so CI and other machines stay pinned
too.

### Immutable image for CI

With `YARD_IMMUTABLE=true`, the tools are installed during the image build
instead of at container start, so a CI job doesn't have to download them on
every run. `compose.ci.yaml` removes the host mounts and the home volume, and
mounts only the checked-out sources:

```nu
docker compose -f compose.yaml -f compose.ci.yaml up --build
```

### Same setup locally and on CI

Local development and CI use the same Containerfile, the same `yard` scripts and
the same `mise.toml`, `mise.lock` and `packages.nuon`. A tool version or package
that works locally is exactly what CI gets.

### Reusable in other projects

`.yard` holds nothing specific to a project and can be copied as-is. It installs
only the distro packages yard itself needs. Each project describes the rest in
files at its root:

- `packages.nuon`: extra distro packages, such as build dependencies of its
  tools (`[]` for none)
- `mise.toml` and `mise.lock`: the tools
- `compose.yaml`, `compose.ci.yaml` and `.devcontainer.json`: the project name,
  repository URL and SSH port (each project needs its own port to run alongside
  others)
- `.containerignore`: the files the build may see

# Setup

## Isolated Podman machine

Create an isolated Podman machine (only the `~/share` directory can be mounted
in containers) and make it the default:

```nu
podman machine stop podman-machine-default
podman machine init --volume "$HOME/share:$HOME/share" podman-machine-isolated
podman machine start --update-connection podman-machine-isolated
```

Check whether the Podman socket location inside the Podman VM is correct (the
user should be 501). If it's not, set the `PODMAN_SOCKET` environment variable
to the correct location.

```nu
podman machine ssh podman-machine-isolated 'id -u; ls -l "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/podman/podman.sock"'
```

## SSH authentication to container

Copy your public SSH key into `~/share` so the Podman VM can mount it. A symlink
to `~/.ssh` points outside the VM's shared directory.
```sh
cp ~/.ssh/id_ed25519.pub ~/share/ssh/id_ed25519.pub
```
Add the project's yard host to your SSH config `~/.ssh/config`:
```
Host <project>-yard
    HostName localhost
    Port <port>
    User dev
    ForwardAgent yes
```

### Optional: a key for SSH out of the container

With `ForwardAgent yes`, git and ssh inside the container use the keys from your
host's SSH agent. For sessions without a forwarded agent, you can give the
container its own key. Create it in `~/share` and add the public key to GitHub:

```sh
ssh-keygen -t ed25519 -f ~/share/ssh/id_ed25519_yard
```

The container links it as `~/.ssh/id_ed25519`. Like `id_ed25519.pub`, it isn't
copied, so changing or deleting it in `~/share` takes effect immediately. The
key and the Podman machine are shared by all projects' yards.

## First start

Build and start the container:

```nu
podman compose up -d --build
```

On the first start with a new `<project>-yard` volume, the container installs
all tools from `mise.toml` before it starts the SSH server. That takes a few
minutes, and SSH and Dev Container connections aren't possible until it's done.
Check progress with `podman compose logs -f yard`. If the install fails, for
example without network, the container starts anyway, and the log shows mise's
errors; the next start or `yard install-tools` tries again.

Then connect with `ssh <project>-yard` or as a Dev Container, and clone the
dotfiles into `~` and the project into `~/work/<project>`:

```nu
yard clone
```

This is needed once per volume. Both repositories use SSH URLs, so it needs a
forwarded agent or the optional key above. Until then, `~/work/<project>` only
contains `mise.toml` and `mise.lock` from the image.
