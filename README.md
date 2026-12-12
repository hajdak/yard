# Yard

Yard is a development container for a project, built on
[Nix](https://nixos.org). One image, built from `.yard/Containerfile`, serves
both local development and CI.

The image is built on [Wolfi](https://wolfi.dev) (`wolfi-base`), which gives
the base layout: users, `/etc`, CA certificates, and glibc at the standard
paths, so binaries built for other Linux distributions run as they are, and
Nu, for the `yard` scripts and the login shell. Nix is a static binary from the
project's flake, and every other package the container works with, including
bash and sshd, comes from the flakes too. `docker.io/nixos/nix` only provides a
Nix to download with, and none of its store ends up in the image.

Examples below use `<project>` for the project name (`name:` in the project's
`compose.yaml`) and `<port>` for the SSH port the project's `compose.yaml`
publishes.

## Tools: two Nix profiles

Each profile is a package of the same name in a flake, installed as a Nix
profile in the standard profile location:

| Profile | Flake | Content |
|---|---|---|
| `project` | `flake.nix` | coreutils, bash, git, OpenSSH, Podman, and SDKs such as Rust |
| `user` | `~/.config/yard/flake.nix`, in the dotfiles | Coding agents (from [llm-agents.nix](https://github.com/numtide/llm-agents.nix)) and tools used interactively, such as Yazi and ripgrep |

The profiles are in `/nix/var/nix/profiles/<project>/<name>`, a directory per
project, as every project's yard shares one `/nix` (see [One Nix store for all
projects](#one-nix-store-for-all-projects)). `flake.lock` pins nixpkgs, so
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

1. The `bootstrap` stage, on `docker.io/nixos/nix`, downloads the flake's
   `nix-static` package: Nix as a single static binary, with `nix-store`,
   `nix-env` and the like as links to it.
2. The image starts from `wolfi-base`, pinned by digest, and adds Wolfi's
   `nushell`, and `libstdc++`, which C++ binaries such as native npm modules
   and editor servers need. It then copies in the static Nix, into
   `/usr/local/bin`.
3. `yard-image provision` runs as root. It creates `dev` with Wolfi's
   `adduser`, and `/nix` owned by `dev`, and writes `/etc/nix/nix.conf` and
   `/etc/environment`.
   The latter holds the container's environment (`PATH`, the `YARD_*`
   variables and the like) for what doesn't inherit it: `yard init` passes it
   to SSH sessions with sshd's `SetEnv`.
4. In ci mode, `yard-image bake` installs `project` as its own layer, with
   `yard install project` and `yard clean --all`, the same commands the
   container has.

Nu and Nix are outside `/nix`, so the `yard` scripts run whatever `/nix` holds:
an empty volume, the image's own, or one shared with other projects. The
scripts run on Wolfi's Nu (`#!/usr/bin/nu`), which is also `dev`'s login
shell, and with the static Nix, the only Nix in the container.

The static Nix comes from the project's `flake.lock` as it was when the image
was built. `yard install project` warns when the lock has since moved to
another Nix version: rebuild the image to pick it up. `yard update project`
warns when cache.nixos.org doesn't have the new lock's static Nix for every
system, since image builds would then compile Nix, which takes 10-30 minutes.
Nu's version comes from Wolfi, so it changes with the base image digest.

`.yard/yard-image` holds what the build runs, including `install` and
`clean`, and `.yard/yard` what only the container runs, such as `update`. The
image copies `.yard/yard` last, so changing it doesn't rebuild the layer with
`project`.

Programs from the profiles come first on `PATH`, then Nix in `/usr/local/bin`,
then Wolfi's: Nu, busybox and `apk`. `/bin/sh` is Wolfi's busybox `ash`. A
binary downloaded outside Nix that needs a library Wolfi doesn't have reports
it as "cannot open shared object file"; add its Wolfi package to the `apk add`
line.

To update Wolfi, replace the digest in `.yard/Containerfile` with the one
`latest` has now, the hash of its multi-architecture index:

```nu
nix run nixpkgs#skopeo -- inspect --raw docker://cgr.dev/chainguard/wolfi-base:latest | hash sha256
```

`YARD_MODE` (build argument, also set in the container) decides when the
profiles are installed:

| `YARD_MODE` | `project` | `user` |
|---|---|---|
| `dev` | at container start, into the shared `/nix` volume | at container start once the dotfiles are cloned, into the shared `/nix` volume |
| `ci` | in the image, as its own layer | not installed |

Nix runs single-user as `dev`, without a daemon and without root: `dev` owns
`/nix`.

## Use cases

### Long-running development container

The container is meant to stay up for days, not to be thrown away after each
task. Two volumes keep everything across restarts and rebuilds:

- `<project>-yard` at `/home/dev`: the project checkout, dotfiles, shell history
- `yard-nix` at `/nix`, shared by every project's yard: the Nix store and
  profiles, and Nix's cache (`/nix/cache`, set with `NIX_CACHE_HOME`)

### One Nix store for all projects

All yards on a machine share the `yard-nix` volume, so a store path two
projects use, such as the same nixpkgs' bash or JDK, is downloaded and stored
once. Each project's profiles have a directory of their own,
`/nix/var/nix/profiles/<project>`, and every container sees all of them. The
volume is `external` in `compose.yaml`, so no project owns it and `podman
compose down -v` doesn't remove it; it's created once (see [First
start](#first-start)).

Nix and Nu, which the `yard` scripts run with, aren't in `/nix`, so a new
project's yard starts on the shared volume like on an empty one: it installs
its profiles, downloading only the store paths that aren't there yet. Two
containers can install at the same time, as Nix locks the store.

Garbage collection is shared too, so it's left to `yard clean`, run by hand:

- It deletes old generations of every project's profiles, not only of the
  container's own. Current generations always stay.
- It sees what other containers' running Nix commands use, but not what their
  other processes use. `yard clean --all` can delete an old generation another
  project's container still runs a program from, such as sshd; restart that
  container. Generations from the last 30 days, which plain `yard clean` keeps,
  aren't affected.
- A root outside `/nix`, such as a `result` link from `nix build` or a
  nix-direnv environment, is in a home volume other containers don't have, so
  their collection deletes what it keeps. `yard install` uses profiles, which
  are in `/nix`, and creates no such roots.

Each project's image has the static Nix of its own `flake.lock`, so different
Nix versions use the one store. Keep the projects' nixpkgs reasonably current:
a newer Nix may upgrade the store's database, which an older one then can't
open until its image is rebuilt.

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

Each command also takes `project` (the project's flake) or `user` (the
dotfiles' flake), to act on only one, such as `yard update user` for the
latest coding agents.

Commit and push `~/.config/yard/flake.lock` in the dotfiles, so other yards get
the same tools on their next start (after a `git pull` in `~`).

Only store paths that changed are downloaded. A profile keeps its earlier
generations, so `nix profile rollback --profile /nix/var/nix/profiles/<project>/<name>`
undoes an update. `yard clean` removes generations older than 30 days and
the store paths nothing uses any more, and `yard clean --all` all old
generations, of every project (see [One Nix store for all
projects](#one-nix-store-for-all-projects)). Every container start runs
`yard install`, but not `yard clean`.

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

With `YARD_MODE=ci`, the `project` profile is installed during the image
build, in its own layer, so a CI job doesn't have to download it on every run.
The layer keeps only the current `project`: the nixpkgs source and old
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

- `flake.nix` and `flake.lock`: the `project` and `nix-static` packages.
  `project` must contain `bashInteractive`, `gitMinimal` (or `git`) and
  `openssh`; `nix-static` is `pkgsStatic.nix`.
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

Create the shared Nix volume, once per machine (the first project's start
fails with "external volume not found" without it):

```nu
podman volume create yard-nix
```

Build and start the container:

```nu
podman compose up -d --build
```

On the first start of a project, the container installs the `project` profile
before it starts the SSH server. That takes a few minutes for the first project
on a machine (a few GB of downloads), less for the next ones, which reuse what
the store has. SSH and Dev Container connections aren't possible until it's
done. Check progress with `podman compose logs -f
yard`.

If the install fails, for example without network, the log shows the errors.
Without `project` there is no SSH server yet, so the container stops; fix the
cause and start it again (`podman compose up -d`), which retries the install.
Once `project` is installed, a later failed install only leaves the profiles as
they were, and the container starts as usual.

Then connect with `ssh <project>-yard` or as a Dev Container, and clone the
dotfiles into `~` and the project into `~/work/<project>`. Each clone that
succeeds is followed by installing the profile from its flake: `user` from
the dotfiles, `project` from the project (its lock may differ from the image's
copy). A repository that's already there is skipped.

```nu
yard setup
```

This is needed once per home volume. Both repositories use SSH URLs, so it
needs a forwarded agent or the optional key above. Until then,
`~/work/<project>` only contains `flake.nix` and `flake.lock` from the image,
and there are no tools.

To start a project's profiles over, remove its directory in the shared
volume, from its yard, and restart the container, which installs them again:

```nu
rm -r /nix/var/nix/profiles/<project>
```

To start the whole store over, for every project, stop all yards and remove
the volume, then create it again:

```nu
podman volume rm yard-nix
podman volume create yard-nix
```
