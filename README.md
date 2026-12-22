# Yard

## Introduction

Yard is a development container for a project, built on
[Nix](https://nixos.org). You connect to it over SSH or as a Dev Container,
and work in it, with coding agents, editors and your shell, for days at a
time. One image, built from this repository's `Containerfile`, serves every
project, both for local development and for CI: the container's environment
names the project when it starts, and the project's own flake says which
tools it needs.

Highlights:

- **Everything from Nix.** The image is built from scratch: Nix, Nu, bash,
  git, sshd and everything else come from Nix flakes, pinned by their
  `flake.lock`. Every machine and every CI run gets exactly the same versions.
- **One image for every project.** A project adds a `flake.nix` with its
  SDKs and a `compose.yaml`; nothing about it is in the image.
- **Three layers of tools.** The image's tools, the same everywhere; the
  project's SDKs, from its repository; and your own tools and coding agents,
  from your dotfiles, the same in every project.
- **Quick tool updates.** The project's and your tools are Nix profiles,
  installed at every start: updating them, the coding agents included, needs
  no new image.
- **One Nix store for all projects.** All yards on a machine share one `/nix`
  volume, so what two projects use is downloaded and stored once.
- **Long-running.** Two volumes keep the home and the store across restarts
  and image upgrades.
- **An environment per workspace.** Each checkout and worktree gets the tools
  its own `flake.lock` pins, with direnv, in shells, editors and agents.
- **Same setup locally and on CI.** CI runs the same image, the same start and
  the same lock files, with `/nix` cached between runs: a tool that works
  locally is the one CI gets.
- **Runs binaries from elsewhere.** A loader at the standard path runs
  binaries built for other Linux distributions, such as editor servers and
  native npm modules.
- **No root.** Nix runs single-user as `dev`, and so does sshd.

Examples below use `<project>` for the project name (`name:` in the project's
`compose.yaml`) and `<port>` for the SSH port the project's `compose.yaml`
publishes.

## Usage

### Before you start

Once per machine:

1. **Podman,** with `podman compose`. On macOS and Windows, its default
   machine mounts your home directory, which is all yard needs (for a machine
   that can mount less, see [An isolated Podman
   machine](#an-isolated-podman-machine)).
2. **Your public SSH key in `~/share/ssh`,** where containers can read it:

   ```sh
   mkdir -p ~/share/ssh
   cp ~/.ssh/id_ed25519.pub ~/share/ssh/id_ed25519.pub
   ```

   Copy it rather than link it: a link to `~/.ssh` points outside what a
   Podman machine may mount. The container links it as its
   `~/.ssh/authorized_keys`.
3. **The shared Nix volume,** which every project's yard uses (a project's
   start fails with "external volume not found" without it):

   ```nu
   podman volume create yard-nix
   ```

Optionally, give containers a key of their own for SSH out of them, such as
`git push`. With `ForwardAgent yes` (see [Connecting](#connecting)), git and
ssh inside use the keys from your host's SSH agent; this key is for sessions
without a forwarded agent. Create it in `~/share` and add the public key to
GitHub:

```sh
ssh-keygen -t ed25519 -f ~/share/ssh/id_ed25519_yard
```

The container links it as `~/.ssh/id_ed25519`. Neither key is copied, so
changing or deleting one in `~/share` takes effect immediately. Both are
shared by all projects' yards.

### Using yard in a project

The image holds nothing specific to a project. Each project describes the
rest in files at its root:

- `compose.yaml`: the container, with the image, the project's name and
  repository, the volumes and the SSH port.
- `flake.nix` and `flake.lock`: the `project` package, with the project's
  SDKs, and `devShells.default`, a dev shell with the same packages, for
  [workspace environments](#workspaces): one list for both. The tools every
  yard needs, sshd included, are in the image.
- `.envrc`: `use flake`, the dev shell for direnv.
- `.devcontainer.json`: for Dev Container clients, pointing at the `yard`
  service in `compose.yaml`.
- `compose.ci.yaml`, for CI: only changes the mounts and the mode (see
  [CI](#ci)).

A `compose.yaml` for a project:

```yaml
name: <project>

services:
  yard:
    image: ghcr.io/hajdak/yard:1.2.3
    hostname: ${COMPOSE_PROJECT_NAME}-yard
    # dev as your user, and no SELinux separation, for the ~/share mount.
    userns_mode: keep-id:uid=1000,gid=1000
    security_opt:
      - label=disable
    environment:
      YARD_PROJECT_NAME: ${COMPOSE_PROJECT_NAME}
      YARD_PROJECT_REPO: git@github.com:<you>/<project>.git
      YARD_DOTFILES_REPO: git@github.com:<you>/dotfiles.git
    init: true
    volumes:
      - yard:/home/dev
      - nix:/nix
      - ${HOME}/share:/home/dev/share:rw
    ports:
      - "127.0.0.1:<port>:2222"

volumes:
  yard:
    name: ${COMPOSE_PROJECT_NAME}-yard
  nix:
    name: yard-nix
    external: true
```

Each project needs its own `<port>`, to run alongside others.

The image is a release, by its version (see [Upgrading
yard](#upgrading-yard)). The container's `environment` names the project:

| Variable | |
|---|---|
| `YARD_PROJECT_NAME` | The project's name, usually `${COMPOSE_PROJECT_NAME}`: its directory `~/work/<project>`, and its profiles' directory in `/nix`. Required |
| `YARD_PROJECT_REPO` | The project's repository, which `yard setup` clones. Required |
| `YARD_DOTFILES_REPO` | Your dotfiles' repository, with the `user` flake. Optional |
| `CONTAINER_HOST` | The host's Podman socket, for a project that runs containers (see [Running containers](#running-containers)). Optional |
| `TZ` | The time zone, such as `Europe/Warsaw`; UTC without it. Optional |

The container doesn't start without the required ones.

Two volumes keep everything across restarts and upgrades:

- `<project>-yard` at `/home/dev`: the project checkout, dotfiles, shell history;
- `yard-nix` at `/nix`, `external` and shared by every project's yard: the
  Nix store and profiles, and Nix's cache. No project owns it, so `podman
  compose down -v` doesn't remove it.

### First start

In the project, start the container:

```nu
podman compose up -d
```

On the first start of a project, `~/work/<project>` is empty: the image has
no project, so there's no `project` profile to install yet, and the container
starts with only the image's tools, sshd and git among them.

Connect with `ssh <project>-yard` or as a Dev Container (see
[Connecting](#connecting)), and clone the dotfiles into `~` and the project
into `~/work/<project>`:

```nu
yard setup
```

Each clone that succeeds is followed by installing the profile from its
flake: `user` from the dotfiles, `project` from the project. A repository
that's already there is skipped. This is needed once per home volume. Both
repositories use SSH URLs, so it needs a forwarded agent or the container's
own key. Installing `project` takes a few minutes for the first project on a
machine (a few GB of downloads), less for the next ones, which reuse what the
store has.

From then on, every start installs the profiles from the flakes' lock files
before it starts the SSH server, so SSH and Dev Container connections wait
for it; check progress with `podman compose logs -f yard`. If the install
fails, for example without network, the log shows the errors, and the
container starts as usual with the profiles as they were. Fix the cause and
run `yard install`, or restart the container.

### Connecting

There are two ways to work in the same container:

- **SSH:** connect to `<port>` on `localhost`. sshd runs as `dev` on port 2222
  inside the container. Add the project's yard to `~/.ssh/config`:

  ```
  Host <project>-yard
      HostName localhost
      Port <port>
      User dev
      ForwardAgent yes
  ```

  Agent forwarding makes your host's keys available inside. Editors that work
  over SSH, such as Zed, and tools such as Rex connect the same way.
- **Dev Container:** the project's `.devcontainer.json` points VS Code and other
  Dev Container clients at the `yard` service in `compose.yaml`.

`dev`'s login shell is Nu. Every session, SSH, Dev Container or `podman
exec`, gets the container's environment, `PATH` with the profiles included.

### Tools

Three sets of tools are on `PATH`, in this order:

| | Where it's defined | What's in it |
|---|---|---|
| `project` | `flake.nix` in the project | The project's SDKs, such as Rust, the JDK with Maven, and Bun |
| `user` | `~/.config/yard/flake.nix`, in the dotfiles | Coding agents (from [llm-agents.nix](https://github.com/numtide/llm-agents.nix)) and tools you use interactively, such as Yazi and ripgrep |
| image | `flake.nix` in this repository | What every yard needs: Nu, bash, coreutils, git, OpenSSH, curl, direnv and the like |

`project` comes first, so its pinned SDKs win over the same tools in `user`,
which CI doesn't install. Tools installed outside Nix (`npm -g`, `pip
--user`, self-updating agents) go to `~/.local/bin`, which comes after both
profiles, so it can't hide their tools, but before the image's.

#### Adding a tool

Add it to the list in `~/.config/yard/flake.nix`, or to `project` in the
project's `flake.nix` if the project needs it, and install:

```nu
yard install
```

In a git checkout, Nix only sees files git tracks, so `git add` new files
first. Commit and push the flake: other yards get the tool on their next start.

#### Updating tools

Tools such as coding agents release new versions often. Every container
start sets the profiles to what `~/work/<project>/flake.lock` and
`~/.config/yard/flake.lock` say, so updating them doesn't need a new
image:

```nu
yard update   # the latest of everything in both lock files
yard install  # set the profiles to them, without a restart
```

Each command also takes `project` (the project's flake) or `user` (the
dotfiles' flake), to act on only one, such as `yard update user` for the
latest coding agents. Only store paths that changed are downloaded.

Commit and push the lock file, `flake.lock` in the project, or
`~/.config/yard/flake.lock` in the dotfiles, so other yards get the same
tools on their next start (after a `git pull` in `~` for the dotfiles).

#### Binary caches

The image's Nix uses `cache.nixos.org`. A flake that needs another cache,
such as the coding agents' `cache.numtide.com`, sets it in
`~/.config/nix/nix.conf` in the dotfiles, next to the `user` flake:

```
extra-substituters = https://cache.numtide.com?priority=50
extra-trusted-public-keys = niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g=
```

Priority 50 puts it after `cache.nixos.org` (40), so it only serves what that
cache lacks. Without it, the agents are built from source.

### What's installed and what changed

`yard status` shows the state of the yard and of the `/nix` it shares:

- this yard's release, its image version, and the nixpkgs revision its
  `flake.lock` pins;
- the project, its repository, and whether its flake is there yet;
- its profiles: the current generation, when it was installed and its store
  path;
- the images in `/nix`, their release and version, when a yard last used each
  and whether it's this yard's;
- the projects in `/nix`, when their yard last started, and their profiles;
- the workspaces' environments in `/nix`, of every project, and when each was
  last loaded.

`yard list` shows the packages of the image and of both profiles, with their
versions, and `yard list image`, `yard list project` or `yard list user` those
of one. They're what's installed now, not what a newer lock file would
install. To find one:

```nu
yard list | find git
```

`yard list workspaces` shows the environments of this project's
[workspaces](#workspaces): each directory, when it was last loaded, and its
dev shell's packages, with their versions.

`yard history` (or `yard history project` or `yard history user`) shows what
each install changed, generation by generation, such as `git: 2.50.1 →
2.51.0`, with sizes. To undo an update:

```nu
nix profile rollback --profile /nix/var/nix/profiles/yard/projects/<project>/<name>
```

`cat /etc/os-release` shows the release too, as `VERSION_ID`, and the image's
version as `BUILD_ID`.

### Workspaces

A workspace is a directory in `~/work` with an `.envrc`, such as a project's
main checkout or a worktree.

The `project` profile is what the main checkout, `~/work/<project>`, pins:
it's on `PATH` everywhere. A worktree on another branch can pin other tools
in its own `flake.lock`, so each workspace also gets its own environment, from
its project flake's dev shell. Entering the directory loads the shell's tools
in front of `PATH`, and the variables its packages set, such as `JAVA_HOME` or
`PKG_CONFIG_PATH`; leaving it unloads them. Only the first time takes a
moment, and again after the directory's `flake.nix` or `flake.lock` changes. A
new worktree needs no `direnv allow`. Outside `~/work`, direnv
loads nothing, even after `direnv allow`.

How each tool gets a workspace's environment:

- Interactive Nu, over SSH or in Rex: automatically, before each prompt.
- Zed over SSH: its own direnv support, with `"load_direnv": "direct"` in its
  settings.
- VS Code and other Dev Container clients: a direnv extension.
- Coding agents: start them from a shell in the workspace; they inherit its
  environment, and so do the commands they run. One agent per worktree.
- Other commands: `direnv exec <directory> <command>`.

Everything else, such as non-interactive SSH commands, has the profiles.

`yard list workspaces` shows the environment of each of the project's
workspaces, as it was last loaded, with its packages. `yard status` shows the
workspaces of every project.

### Running containers

A yard has no container engine of its own. A project that runs containers,
such as Testcontainers or a database from a compose file, uses the host's
Podman:

- `podman` and `docker-compose` (for `podman compose`) in its flake;
- the host's Podman socket, mounted by its `compose.yaml`, and
  `CONTAINER_HOST` pointing at it:

  ```yaml
  services:
    yard:
      environment:
        CONTAINER_HOST: unix:///run/podman/podman.sock
      volumes:
        - type: bind
          source: ${PODMAN_SOCKET:-/run/user/501/podman/podman.sock}
          target: /run/podman/podman.sock
          bind:
            create_host_path: false
  ```

The socket's path is inside the Podman machine, and depends on its user, 501
above. Check it, and if it differs, set `PODMAN_SOCKET` on the host:

```nu
podman machine ssh 'id -u; ls -l "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/podman/podman.sock"'
```

### Binaries from outside Nix

A binary downloaded outside Nix, such as a native npm module or an editor
server, runs as on other distributions. It gets glibc, libstdc++, zlib and
OpenSSL. One that needs another library reports it as "cannot open shared
object file". The libraries are the image's, in `nixLdLibraries` in this
repository's `flake.nix` (see [nix-ld](#nix-ld)): ask for one there, or add it
in your own build (see [Building the image](#building-the-image)).

### Cleaning up /nix

`/nix` is shared by every project's yard, so nothing is collected
automatically. Run it by hand:

```nu
yard clean                    # what no yard has used for 30 days
yard clean --days 7           # what no yard has used for 7 days
yard clean --old-generations  # also old generations from those days
```

30 days is the default; `--days` sets another number of days for everything
below.

- It deletes the images and the projects' profiles that no yard has
  started with for 30 days, except its own. A yard that runs longer than that
  without a restart can lose them: restart it. To keep a project's profiles
  anyway, start its yard once in a while.
- It deletes old generations of every project's profiles, not only of the
  container's own: those replaced more than 30 days ago, or with
  `--old-generations` all of them. Current generations always stay.
- It deletes the workspaces' environments that haven't been loaded for 30
  days, and those of its own project's directories that are gone.
- Then it deletes the store paths nothing uses any more.

Of the images and projects `yard status` lists, `yard clean` would
delete those last used more than 30 days ago that aren't this yard's; of the
workspaces, all last loaded that long ago, this project's too.

To delete something sooner, delete it in `/nix/var/nix/profiles/yard`, which
has everything yard keeps in `/nix`, and run `yard clean`:

| To delete | Remove |
|---|---|
| an image | `images/<release>-<version>` |
| a project's profiles and environments | `projects/<project>` |
| a workspace's environment, not its files | `projects/<project>/workspaces/<path in ~/work>`, with `+` for `/` |

Store paths something else uses stay. A running yard needs its image
and its profiles: they come back when it restarts.

Caveats:

- It sees what other containers' running Nix commands use, but not what their
  other processes use. `yard clean --old-generations` can delete an old
  generation another project's container still runs a program from, such as
  sshd; restart that container. Generations in use in the last 30 days, which
  plain `yard clean` keeps, aren't affected.
- A root outside `/nix`, such as a `result` link from `nix build`, is in a
  home volume other containers don't have, so their collection deletes what it
  keeps. Use `nix build --no-link`, or a profile.

### Starting over

To start a project's profiles and workspace environments over, remove its
directory in the shared volume, from its yard, and restart the container,
which installs the profiles again; direnv makes the environments again:

```nu
rm -r /nix/var/nix/profiles/yard/projects/<project>
```

To start the whole store over, for every project, stop all yards and remove
the volume, then create it again:

```nu
podman volume rm yard-nix
podman volume create yard-nix
```

### Upgrading yard

Releases have semantic versions, which say what upgrading takes:

- **Major** (`2.0.0`): a project has to change something, such as a
  `YARD_*` variable, a volume or path, the flake outputs it provides, or a
  tool the image no longer has. Read the release notes first.
- **Minor** (`1.3.0`): something new, such as a tool or a command, that
  needs nothing from projects.
- **Patch** (`1.2.4`): a nixpkgs update or a fix.

Each release is tagged by its version, such as `1.2.3`, and also `1.2`, `1`
and `latest`, which follow the latest release of their series. In
`compose.yaml`:

- `ghcr.io/hajdak/yard:1.2.3`: exactly that image, so CI is reproducible,
  and upgrades are deliberate. Recommended.
- `ghcr.io/hajdak/yard:1`: the latest `1.x`, with every fix and new tool,
  but no change a project would have to follow.

To upgrade, change the version and recreate the container:

```nu
podman compose up -d
```

The new version comes into `/nix` on that start. Yards of other projects keep
running theirs, side by side, until they're upgraded too (see [Image
versions](#image-versions)). `yard status` shows the release a yard runs.

### CI

CI runs the same image as development, and installs `project` at container
start the same way, into a `/nix` that CI keeps in its cache between runs, so
a run downloads only what the cached `/nix` doesn't have. `compose.ci.yaml`
replaces the host mounts and both volumes with the checked-out sources and
`/nix` from the directory `YARD_NIX_DIR`, and passes `CI` into the container
(`true` on CI systems such as GitHub Actions): a failed install then fails
the run, instead of leaving an older profile from the cached `/nix`, and
tools in the container see they run in CI. There are no dotfiles, so no
`user` profile.

A project's `.github/workflows/ci.yaml`:

1. restores `/nix` from the cache, keyed on the project's `flake.lock`; after
   a lock change it restores the latest `/nix` instead, so only what changed
   is downloaded;
2. gets the yard image and runs the project's commands in it;
3. if the locks changed, runs `yard clean --old-generations`, so `/nix` keeps
   only what the current profiles use and the images of the last 30 days, and
   saves it under the new key.

The cache stores `/nix` as one archive, so every run restores the whole of
it, and a run with new locks saves the whole of it again. To run it locally:

```nu
YARD_NIX_DIR=<dir> docker compose -f compose.yaml -f compose.ci.yaml run --rm -T yard <command>
```

`<dir>` must belong to uid 1000, `dev` in the container. Set `CI=true` to run
it as CI does.

### Commands

| Command | |
|---|---|
| `yard setup` | Clone the dotfiles and the project, and install their profiles |
| `yard install [project\|user]` | Set the profiles to their flakes' lock files |
| `yard update [project\|user]` | Update the flakes' lock files |
| `yard status` | The state of this yard and of the shared `/nix` |
| `yard list [image\|project\|user]` | Installed packages, with versions |
| `yard list workspaces` | The project's workspaces' environments, with their packages |
| `yard history [project\|user]` | What each install changed |
| `yard clean [--days N] [--old-generations]` | Delete from `/nix` what no yard has used for 30 days, or `N` |

`yard --help` and `yard <command> --help` show more.

### Additional setup

Not needed to use yard: for a stricter host, and for building yard itself.

#### An isolated Podman machine

Podman's default machine on macOS and Windows mounts your whole home
directory, so a container could mount any of it. A machine that mounts only
`~/share`, all yard needs, keeps the rest out of reach. Create one and make it
the default:

```nu
podman machine stop podman-machine-default
podman machine init --volume "$HOME/share:$HOME/share" podman-machine-isolated
podman machine start --update-connection podman-machine-isolated
```

Its socket's path may differ: check it as in [Running
containers](#running-containers).

#### Building the image

In a checkout of this repository, build the image:

```nu
podman build -t yard .
```

It's `localhost/yard:latest`; name it as a project's `image:` to use it, or
with a variable that defaults to a release, such as
`${YARD_IMAGE:-ghcr.io/hajdak/yard:1.2.3}`, set to it only where you want the
local build. A local build's release is `dev`.

To update the image's tools, update the lock file first, then build:

```nu
nix flake update   # the latest nixpkgs
podman build -t yard .
```

The build fails with a message if the nixpkgs revision has no statically
linked Nix in the binary cache (see [Static Nix](#static-nix)): wait for the
next `nixos-unstable`, or pin `flake.lock` back.

#### Releasing

A version tag pushed to GitHub releases the image:
`.github/workflows/release.yaml` builds it for `linux/arm64` and
`linux/amd64`, each on a runner of its own architecture, and pushes it to
`ghcr.io/hajdak/yard`, tagged as in [Upgrading yard](#upgrading-yard):

```nu
git tag v1.2.3
git push origin v1.2.3
```

Choose the version by what upgrading takes, as there. A pre-release, such as
`v1.3.0-rc.1`, is tagged only as itself. The version is in the image as
`VERSION_ID` in `/etc/os-release` and as its `org.opencontainers.image.version`
label.

## Architecture

### Everything in /yard

Everything yard adds to the image is in `/yard`, so `ls -l /yard` shows the
state of a yard at a glance:

```
/yard/
├── bin/                # Nix, statically linked, and the yard scripts
├── direnv/             # direnv's configuration, for workspace environments
├── flake.nix           # this repository's, what the image package is built from
├── flake.lock
├── nix/                # the image's /nix again, as hardlinks
└── packages/           # what the tools on PATH come from
    ├── image   → /nix/store/<version>-yard-image
    ├── project → /nix/var/nix/profiles/yard/projects/<project>/project
    └── user    → /nix/var/nix/profiles/yard/projects/<project>/user
```

Only what other programs look for at standard paths is outside it: `/etc`
(`passwd`, `group`, `nsswitch.conf`, `os-release`, `nix/nix.conf`,
`environment`, CA certificates, `services`, `protocols`), `/bin/sh`,
`/usr/bin/env`, `/usr/share/zoneinfo`, the loader, all generated, most of them
links into `/yard/packages/image`, and Nu's
`/usr/share/nushell/vendor/autoload/yard-shell.nu`.

`/yard/flake.nix` and `flake.lock` are what the image package was built from,
as `/etc/nixos` is for NixOS. Like the rest of the image they're fixed by the
build: change this repository and rebuild. `nix build path:/yard#image` builds
the same package again.

### Nix, the image package and two profiles

Each comes from a package of the same name in a flake:

| | Flake | Content |
|---|---|---|
| `nix` | `flake.nix` (yard) | Nix, statically linked (`nixStatic`): `/yard/bin/nix`, outside `/nix`, so it runs before anything is in a `/nix` volume |
| `image` | `flake.nix` (yard) | Everything else the image is made of: Nu, CA certificates, time zones, [nix-ld](https://github.com/nix-community/nix-ld), direnv, and the container's tools. Fixed by the image: `/yard/packages/image` |
| `project` | `flake.nix` (project) | The project's SDKs |
| `user` | `~/.config/yard/flake.nix`, in the dotfiles | Coding agents and tools used interactively |

The image holds only what every yard needs. Anything a project needs, even a
large tool such as Podman, is in its own flake: the image stays small, each
project pins its own versions, and the store keeps once what projects share.

`project` and `user` are Nix profiles, installed at every start, in
`/nix/var/nix/profiles/yard/projects/<project>/<name>`, a directory per
project, as every project's yard shares one `/nix` (see [One Nix store for all
projects](#one-nix-store-for-all-projects)). The image doesn't know the
project, so `PATH` has them through links at the same path in every yard,
`/yard/packages/{project,user}`, which `yard-start` points at the
project's at every start. Each flake's `flake.lock` pins nixpkgs, so every
machine and CI run gets the same versions.

`user` is the same in every project, so its flake is in the dotfiles
repository rather than in each project. The coding agents are updated there
once for all projects, and the daily updates never touch a project's
repository or image build. Each of the flake's inputs keeps its own nixpkgs:
the agents use llm-agents.nix's, which that project builds, tests and caches
them with, and the other tools `nixos-unstable`. The store keeps once whatever
the nixpkgs revisions, the one for `project` included, have in common, so
close revisions cost little extra space.

The agents' binary cache is set in `~/.config/nix/nix.conf`, in the dotfiles
too, rather than in the image: it belongs to the flake that needs it. Nix
reads that file after `/etc/nix/nix.conf`, and as it runs as `dev` without a
daemon, every setting in it applies. A flake's own `nixConfig` would need
`accept-flake-config`, which would let any flake add caches.

Where each comes from:

| | `image` | `project` | `user` |
|---|---|---|---|
| Development | copied into the shared `/nix` volume at container start, if it isn't there; updated with a new image | at container start, into the shared `/nix` volume, once the project is cloned; an install failure leaves the profiles as they were | at container start, into the shared `/nix` volume, once the dotfiles are cloned |
| CI (`CI=true`) | copied into CI's cached `/nix` at container start, if it isn't there | at container start, into CI's cached `/nix`; an install failure fails the run | not installed: there are no dotfiles |

### How the image is built

The image is built from scratch: everything in it comes from the flake,
including Nix. `docker.io/nixos/nix` only provides a Nix to download with,
and none of its store ends up in the image.

1. The `bootstrap` stage, on `docker.io/nixos/nix`, gets the `nix`
   package from the binary cache only, never building it (see [Static
   Nix](#static-nix)), and copies the binary to `/yard/bin`. With it, it
   copies the closure of the `image` package into a separate store:
   what building it needed stays in that stage. It links
   `/yard/packages/image` to the package, whose store path is the image's
   version (see [Image versions](#image-versions)), and makes `/yard/nix`,
   the same store again, as hardlinks.
2. The image starts from `scratch` and copies in `/nix` and `/yard/nix`, in
   one layer, so they take the space of one, owned by `dev`; then `/yard`,
   with Nix, `flake.nix` and `flake.lock`, and the `yard-image` script with
   `yard-paths.nu`, which it needs.
3. `yard-image provision` runs as root with Nu from `/yard/packages/image`,
   in exec form, as there is no shell before it. It writes `/etc/passwd`,
   `/etc/group` with `dev` and `/etc/nsswitch.conf` first, so what follows can
   name users and groups. It links the base layout into `/yard/packages/image`
   (`/bin/sh`, `/usr/bin/env`, the loader, `/etc/ssl/certs`,
   `/etc/services`, `/etc/protocols`, `/usr/share/zoneinfo`), creates `/tmp`,
   `/root` and `dev`'s directories, and writes `/etc/os-release` and
   `/etc/nix/nix.conf`. It creates `/etc/environment`, owned by `dev`, for
   `yard-start` to fill at every start, and lets `dev` add the profile
   links to `/yard/packages`, but not delete root's `image` link (mode
   `1775`). Nothing in the image depends on a project.
4. The image copies in `yard-shell.nu`, `direnv/` and, last, `yard-start` and
   `yard`, so changing them rebuilds only those layers, not the image package.

Each script runs at a different time: `yard-image` at the build, `yard-start`
when a container starts, and `yard` when you use it. They share the paths in
`yard-paths.nu`, and run on Nu from `/yard/packages/image`, which is also
`dev`'s login shell.

`/etc/os-release` names the OS `yard`, not NixOS nor like any distribution:
tools that see those look for what a yard doesn't have, such as
`nixos-rebuild` or `apt-get`. Its `VERSION_ID` is the release's version, from
the `YARD_VERSION` build argument the release workflow passes, which tools
compare as a version number. The argument is declared just before
`provision`, so a new version reruns only that and what follows, not the
image package's layers. A local build has `dev`. Its `BUILD_ID` is the
image's version, the package's hash, which differs between architectures and
tells local builds apart.

#### Static Nix

Nix in `/yard/bin` is nixpkgs' `nixStatic`, from the same nixpkgs as the rest,
so it runs from outside `/nix`, which a volume hides. Hydra builds and caches
it, but it's not among the jobs a channel waits for: a nixpkgs revision it
failed for has none in the cache. The build gets it from the cache only
(`--max-jobs 0`), so it fails then, with a message, instead of building it
with a musl toolchain for an hour or more.

### Container start

The entrypoint, `nix shell /yard/packages/image --command yard-start
entrypoint`, first copies what `/nix` lacks of the image package (see [Image
versions](#image-versions)). Then `yard-start entrypoint` sets the container
up for its project, from its environment:

1. creates `~/work/<project>`;
2. links `project` and `user` in `/yard/packages` to the project's profiles;
3. marks the image and the project as used, for `yard clean`;
4. installs the profiles: a failure is reported and the container starts
   anyway, except in CI;
5. links the SSH keys from `~/share/ssh`, without overwriting real key files,
   and creates sshd's host key in the home volume, once, so the yard keeps its
   identity across image rebuilds;
6. writes `/etc/environment` and sshd's configuration;
7. runs the image's command, `yard-start sshd`, sshd in the foreground, as
   `dev` on port 2222.

The install comes before sshd starts, so connections wait for it rather than
getting a session with the profiles of before. The `YARD_*` variables are
fixed when the container is created, so this runs at every start and isn't a
command.

#### The environment of sessions

The container's environment (`PATH`, the `YARD_*` variables, `NIX_LD`,
`LANG`, `TZ`, `TERMINFO_DIRS`, `DIRENV_CONFIG` and the like) is what
`podman exec` and Dev Containers get. Not everything inherits it, so `yard
entrypoint` writes it to `/etc/environment` too:

- sshd passes it to SSH sessions with `SetEnv`;
- tools such as Rex read `/etc/environment` for SSH remotes, and see only
  that and `PATH`;
- Nu sessions read it with `yard-shell.nu`, in Nu's vendor autoload directory,
  which Nu loads after the user's config. It only adds the variables that
  aren't set and the `PATH` entries that are missing, so a session with a
  cleared environment gets them too, and one that set its own keeps them.

#### PATH

`PATH` has the profiles, `project`, then `user`, then `~/.local/bin`, then
`/yard/packages/image`, then `/yard/bin`, with Nix, then `/usr/bin` and
`/bin`, with only the links into `/yard/packages/image`. `/bin/sh` is bash
from `/yard/packages/image`.

`project` comes first, so its pinned SDKs win over the same tools in `user`,
which CI doesn't install: a tool that works locally is the one CI gets.
`~/.local/bin` comes after both profiles, so it can't hide their tools; it
still comes before the image's.

### One Nix store for all projects

All yards on a machine share the `yard-nix` volume, so a store path two
projects use, such as the same nixpkgs' bash or JDK, is downloaded and stored
once. Each project's profiles have a directory of their own,
`/nix/var/nix/profiles/yard/projects/<project>`, and every container sees all
of them. A new project's yard installs its own profiles, downloading only the
store paths that aren't there yet. Two containers can install at the same
time, as Nix locks the store. Nix's cache (`/nix/cache`, `NIX_CACHE_HOME`) is
in the volume too, so evaluation results and downloaded flake sources are
shared.

Nix runs single-user as `dev`, without a daemon and without root: `dev` owns
`/nix`.

Garbage collection is shared too, so it's left to `yard clean`, run by hand.
Every root that keeps something must be in `/nix`, which all yards see: a
root in a home volume, which other yards don't see, wouldn't keep anything
from their collection. So profiles, images and workspaces' environments
all have their roots in one directory in `/nix`, and each has a time saying
when a yard last used it, which `yard clean` deletes it by:

```
/nix/var/nix/profiles/yard/
├── images/
│   └── <release>-<version>        → /nix/store/<version>-yard-image
└── projects/
    └── <project>/
        ├── project                → project-<n>-link
        ├── project-<n>-link       → /nix/store/<hash>-yard-project
        ├── user                   → user-<n>-link
        ├── user-<n>-link          → /nix/store/<hash>-yard-user
        └── workspaces/
            └── <path in ~/work>/    # with + for /
```

Each `-<n>-link` is a generation of a profile, and a root of its own. It's in
Nix's profiles directory, though not all of it is profiles, as Nix finds
roots there at any depth, and `nix-collect-garbage` old generations. Nix also
links some of these from `/nix/var/nix/gcroots/auto`, and removes those links
itself once what they point to is gone.

#### Image versions

Nix-built programs run only from `/nix/store`, and the `/nix` volume hides the
image's own `/nix`. So the image package, with Nu and what the base layout
links to, must be in the shared `/nix` too. The entrypoint puts it there: Nix
from `/yard/bin`, which needs nothing from `/nix`, runs `nix shell
/yard/packages/image` with `/yard/nix` as its only substituter, which copies
in what `/nix` lacks of the package, and then runs `yard-start entrypoint`.
`/yard/nix` is the image's `/nix` again, under a path no volume hides, as
hardlinks, so it takes no space. Without a volume, or with one that has the
package, nothing is copied; that takes a moment. This works with any `/nix`: a
named volume, a bind mount such as CI's, or none.

The package's store path is the image's version: its hash, such as
`b8mdbjp6by8cfcrxw6s9gs4bznnky14a`, changes whenever `flake.nix` or
`flake.lock` changes anything in the package, and stays the same otherwise, so
two images built from the same flake have the same version and share it. Each
version has its own root in `/nix/var/nix/profiles/yard/images`, which keeps
it from `yard clean` until no yard has used it for 30 days. It's named by the
release, `dev` for a local build, and the version, so two releases with the
same version have a root each. Every start sets the root's time, so its time
says when a yard last used it.

So yards from different images run on one `/nix` side by side, each with its
own Nix, Nu, tools and `/bin/sh`, and an image never changes what another
yard runs. Nix's store database is shared, so the versions' Nix must agree on
its format, as any Nix releases close to each other do.

### Workspace environments

Each workspace's environment is its project flake's dev shell, loaded with
[direnv](https://direnv.net) and
[nix-direnv](https://github.com/nix-community/nix-direnv), from the
project's `.envrc`, `use flake`. Only the project has a dev shell: the image
and `user` are the same in every workspace, and their profiles are on `PATH`.
nix-direnv caches each environment until the directory's `flake.nix` or
`flake.lock` changes.

In Nu, `yard-shell.nu` adds a `pre_prompt` hook that runs `direnv export
json`, as direnv's documentation does, rather than a hook on directory
changes, so it also notices edits to `.envrc` or `flake.lock`. Variables
direnv unsets are removed rather than set to null, and `PATH` stays a list.

direnv's configuration is yard's, in `/yard/direnv` (`DIRENV_CONFIG`, from
`direnv/` in this repository), not the dotfiles':

- every `.envrc` under `~/work` is trusted, so a new worktree needs no
  `direnv allow`;
- outside `~/work`, `direnvrc` stops before the `.envrc` runs, even after
  `direnv allow`;
- each workspace's cache and GC roots are in the project's directory in
  `/nix/var/nix/profiles/yard/projects`, as `workspaces/<path in ~/work>`,
  not in its `.direnv`: every project's yard shares `/nix`, but not homes, and
  would collect what a root in another home keeps. They're per project, as
  homes of different projects can have the same path. The name has `+` for
  `/`, such as `gym+docs` for `~/work/gym/docs`, and `%2B` and `%25` for a `+`
  or `%` in the path itself, so `yard clean` can read the path back and delete
  those whose directory is gone. Every load sets the time, so it can also
  delete those not loaded for 30 days.

`yard list workspaces` reads the project's directories there. A directory's
packages are the `nativeBuildInputs` of nix-direnv's cached environment: the
dev shell's `packages`, without what the standard environment adds to `PATH`.

nix-direnv uses the Nix on `PATH`, `/yard/bin/nix`. nixpkgs' package also
names a fallback Nix, which would add nixpkgs' own Nix to the image, so the
image's points at `/yard/bin/nix` too.

### nix-ld

A binary built for other distributions asks for the standard loader,
`/lib/ld-linux-aarch64.so.1` or `/lib64/ld-linux-x86-64.so.2`. There, the
image links nix-ld, which runs it with glibc's loader and the libraries in
`/yard/packages/image/share/nix-ld/lib` (`NIX_LD`, `NIX_LD_LIBRARY_PATH`),
laid out as NixOS's `programs.nix-ld` does: libstdc++, zlib and OpenSSL. Those
are already in the image for its own tools, so they cost only links.

### Terminals and time zones

`TERMINFO_DIRS` points at the image's terminal descriptions: ncurses' own, and
Ghostty's (`xterm-ghostty`), which ncurses may lack, from Ghostty's
`terminfo` output only, not the application. Programs that draw on the
screen, such as `less` and `top`, need the description of the terminal you
connect from.

`tzdata` is linked as `/usr/share/zoneinfo`, where glibc, Go, Rust and Python
look for time zones, so `TZ` needs nothing else. `LANG` is `C.UTF-8`, which
glibc has built in.

### CI

`CI=true` changes only what a failure does: a failed install fails the
container's start, so a run never passes on an older profile from the cached
`/nix`. Everything else, the image, the start and the lock files, is the same
as in development.
