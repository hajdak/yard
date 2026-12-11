# Yard

Yard is a development container for a project, built on
[Nix](https://nixos.org). One image, built from `.yard/Containerfile`, serves
both local development and CI.

The image is built on [Wolfi](https://wolfi.dev) (`wolfi-base`), which gives
the base layout: users, `/etc`, CA certificates, and glibc at the standard
paths, so binaries built for other Linux distributions run as they are. Every
package the container works with, including Nix, Nu, bash and sshd, comes from
the project's flakes. `docker.io/nixos/nix` only provides a Nix to download
with, and none of its store ends up in the image.

Examples below use `<project>` for the project name (`name:` in the project's
`compose.yaml`) and `<port>` for the SSH port the project's `compose.yaml`
publishes.

## Tools: three Nix profiles

Each profile is a package of the same name in a flake, installed as a Nix
profile in the standard profile location:

| Profile | Flake | Content |
|---|---|---|
| `boot` | `flake.nix` | Nix and Nu: what the image needs before anything else is installed |
| `project` | `flake.nix` | Everything in `boot`, plus coreutils, bash, git, OpenSSH, Podman, and SDKs such as Rust |
| `user` | `~/.config/yard/flake.nix`, in the dotfiles | Coding agents (from [llm-agents.nix](https://github.com/numtide/llm-agents.nix)) and tools used interactively, such as Yazi and ripgrep |

The profiles are in `/nix/var/nix/profiles/<project>/<name>`, a directory per
project, so projects could share one `/nix`. `flake.lock` pins nixpkgs, so
every machine and CI run gets the same versions.

`user` is the same in every project, so its flake is in the dotfiles
repository rather than in each project. The coding agents are updated there
once for all projects, and the daily updates never touch a project's
repository or image build. Each of the flake's inputs keeps its own nixpkgs:
the agents use llm-agents.nix's, which that project builds, tests and caches
them with, and the other tools `nixos-unstable`. The agents come from its
binary cache (`cache.numtide.com`, configured in `/etc/nix/nix.conf`), the rest
from `cache.nixos.org`. The store keeps once whatever the nixpkgs revisions,
the one for `project` included, have in common, so close revisions cost
little extra space.

### How the image is built

1. The `bootstrap` stage, on `docker.io/nixos/nix`, copies the flake's `boot`
   package with `nix copy --profile` into a separate store, `/out/nix`.
2. The image starts from `wolfi-base`, pinned by digest, and adds Wolfi's
   `libstdc++`, which C++ binaries such as native npm modules and editor
   servers need. It then copies in the store, owned by `dev`.
3. `yard-image provision` runs as root with Nu from `boot`. It creates `dev` with
   Wolfi's `adduser`, and writes `/etc/nix/nix.conf` and `/etc/environment`.
   The latter holds the container's environment (`PATH`, the `YARD_*`
   variables and the like) for what doesn't inherit it: `yard init` passes it
   to SSH sessions with sshd's `SetEnv`.
4. In ci mode, `yard-image bake` installs `boot` and `project` as their own
   layer, with `yard install project` and `yard clean --all`, the same
   commands the container has.

The entrypoint is `yard`, run by Nu from `project`, or from `boot` before
`project` is installed. `boot`'s packages are also in `project`, so they share
store paths, and `yard install` keeps `boot` up to date with the others.

`.yard/yard-image` holds what the build runs, including `install` and
`clean`, and `.yard/yard` what only the container runs, such as `update`. The image copies `.yard/yard` last,
so changing it doesn't rebuild the layer with `project`.

Programs from the profiles come first on `PATH`, then Wolfi's: busybox and
`apk`. `/bin/sh` is Wolfi's busybox `ash`. A binary downloaded outside Nix that
needs a library Wolfi doesn't have reports it as "cannot open shared object
file"; add its Wolfi package to the `apk add` line.

To update Wolfi, replace the digest in `.yard/Containerfile` with the one
`latest` has now, the hash of its multi-architecture index:

```nu
nix run nixpkgs#skopeo -- inspect --raw docker://cgr.dev/chainguard/wolfi-base:latest | hash sha256
```

`YARD_MODE` (build argument, also set in the container) decides when the
profiles are installed:

| `YARD_MODE` | `boot` | `project` | `user` |
|---|---|---|---|
| `dev` | in the image; updated at container start | at container start, into the `/nix` volume | at container start once the dotfiles are cloned, into the `/nix` volume |
| `ci` | in the image | in the image, as its own layer | not installed |

Nix runs single-user as `dev`, without a daemon and without root: `dev` owns
`/nix`.

## Use cases

### Long-running development container

The container is meant to stay up for days, not to be thrown away after each
task. Two volumes keep everything across restarts and rebuilds:

- `<project>-yard` at `/home/dev`: the project checkout, dotfiles, shell history
- `<project>-nix` at `/nix`: the Nix store and profiles, and Nix's cache
  (`/nix/cache`, set with `NIX_CACHE_HOME`)

### SSH and Dev Container access

There are two ways to work in the same container:

- **SSH:** connect to `<port>` on `localhost` (see [SSH authentication to
  container](#ssh-authentication-to-container)). Agent forwarding makes your
  host's keys available inside. sshd runs as `dev` on port 2222 inside the
  container, so no root or sudo is needed.
- **Dev Container:** the project's `.devcontainer.json` points VS Code and other
  Dev Container clients at the `yard` service in `compose.yaml`.

### Quick tool updates

Tools such as coding agents release new versions often. In dev mode, every
container start sets the profiles to what `~/work/<project>/flake.lock` and
`~/.config/yard/flake.lock` say, so updating them doesn't need an image
rebuild:

```nu
yard update   # the latest of everything in both lock files
yard install  # set the profiles to them, without a restart
```

Each command also takes `project` (`boot` and `project`, from the project's
flake) or `user` (from the dotfiles' flake), to act on only one, such as
`yard update user` for the latest coding agents.

Commit and push `~/.config/yard/flake.lock` in the dotfiles, so other yards get
the same tools on their next start (after a `git pull` in `~`).

Only store paths that changed are downloaded. A profile keeps its earlier
generations, so `nix profile rollback --profile /nix/var/nix/profiles/<project>/<name>`
undoes an update. `yard clean` removes generations older than 30 days and
the store paths nothing uses any more, and `yard clean --all` all old
generations. Every container start runs `yard install` and then `yard clean`.

To add a tool, add it to the list in `~/.config/yard/flake.nix` (or to `project`
in the project's `flake.nix`, if the project needs it) and run `yard install`.
In a git checkout, Nix only sees files git tracks, so `git add` new files
first.

### One command to start everything

The whole setup is defined in the project's `compose.yaml`, so building and
starting it is a single command:

```nu
podman compose up -d --build
```

### Immutable image for CI

With `YARD_MODE=ci`, the `project` profile is installed during the image build, in
its own layer, so a CI job doesn't have to download it on every run. The layer
keeps only the current `boot` and `project`: the nixpkgs source and old
generations are collected. The `user` profile isn't installed at all.
`compose.ci.yaml` removes the host
mounts and both volumes, and mounts only the checked-out sources:

```nu
docker compose -f compose.yaml -f compose.ci.yaml up --build
```

### Same setup locally and on CI

Local development and CI use the same Containerfile, the same `yard` scripts and
the same `flake.nix` and `flake.lock`. A tool version that works locally is
exactly what CI gets.

### Reusable in other projects

`.yard` holds nothing specific to a project and can be copied as-is. Each
project describes the rest in files at its root:

- `flake.nix` and `flake.lock`: the `boot` and `project` packages. `boot` must
  contain `nix` and `nushell`; `project` must contain all of `boot`, plus
  `bashInteractive`, `gitMinimal` (or `git`) and `openssh`.
- `compose.yaml`, `compose.ci.yaml` and `.devcontainer.json`: the project name,
  repository URL and SSH port (each project needs its own port to run alongside
  others)
- `.containerignore`: the files the build may see

The `user` profile isn't part of a project: it comes from
`.config/yard/flake.nix` in the dotfiles repository (`YARD_DOTFILES_REPO`).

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

On the first start with a new `<project>-nix` volume, the container installs
the `project` profile before it starts the SSH server. That takes a
few minutes (a few GB of downloads), and SSH and Dev Container connections
aren't possible until it's done. Check progress with `podman compose logs -f
yard`.

If the install fails, for example without network, the log shows the errors.
Without `project` there is no SSH server yet, so the container stops; fix the
cause and start it again (`podman compose up -d`), which retries the install.
Once `project` is installed, a later failed install only leaves the profiles as
they were, and the container starts as usual.

Then connect with `ssh <project>-yard` or as a Dev Container, and clone the
dotfiles into `~` and the project into `~/work/<project>`. Each clone that
succeeds is followed by installing the profiles from its flake: `user` from
the dotfiles, `boot` and `project` from the project (its lock may differ from
the image's copy). A repository that's already there is skipped.

```nu
yard setup
```

This is needed once per volume. Both repositories use SSH URLs, so it needs a
forwarded agent or the optional key above. Until then, `~/work/<project>` only
contains `flake.nix` and `flake.lock` from the image, and there are no tools.

The `<project>-nix` volume is filled from the image (just `boot`) when it's
created, and keeps its own profiles afterwards. To start over with the image's,
remove it:

```nu
podman compose down
podman volume rm <project>-nix
```
