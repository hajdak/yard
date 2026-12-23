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

How yard works inside is in [docs/architecture.md](docs/architecture.md).

### Terms

| Term | |
|---|---|
| Yard | A project's development container |
| Project | What a yard is for: a repository, checked out in `~/work/<project>` |
| Image | What yards run, the same for every project |
| Release | An image's number, such as `1.2.3`, or `dev` for a local build |
| Image version | The hash of what's in an image, whatever its release |
| Profile | A set of tools on `PATH`: `project`, the project's, or `user`, your own |
| Generation | A profile as one install left it: the current one, or an old one to roll back to |
| Workspace | A directory in `~/work` with an `.envrc`, such as a project's main checkout or a worktree |
| Environment | The tools and variables a workspace gets, from its own `flake.lock` |
| Root | A link that keeps a package and what it needs in `/nix`; the rest is deleted when cleaning up |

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
- the projects in `/nix`: the version of the image their yard runs, their
  profiles, and when a yard last used them;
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
nix profile rollback --profile /nix/var/nix/profiles/yard/<project>/<name>/<name>
```

`cat /etc/os-release` shows the release too, as `VERSION_ID`, and the image's
version as `BUILD_ID`.

### Workspaces

The `project` profile is what the main checkout, `~/work/<project>`, pins:
it's on `PATH` everywhere. A worktree on another branch can pin other tools in
its own `flake.lock`, so each workspace also gets its own environment, from
its project flake's dev shell. Entering the directory loads the shell's tools
in front of `PATH`, and the variables its packages set, such as `JAVA_HOME` or
`PKG_CONFIG_PATH`; leaving it unloads them. Only the first time takes a
moment, and again after the directory's `flake.nix` or `flake.lock` changes. A
new worktree needs no `direnv allow`. Outside `~/work`, direnv loads nothing,
even after `direnv allow`.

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
repository's `flake.nix` (see [nix-ld](docs/architecture.md#nix-ld)): ask for
one there, or add it in your own build (see [Building the
image](#building-the-image)).

### Cleaning up /nix

`/nix` is shared by every project's yard, so nothing is collected
automatically. Run it by hand:

```nu
yard clean                    # what no yard has used for 30 days
yard clean --days 7           # what no yard has used for 7 days
yard clean --old-generations  # also old generations from those days
yard clean --dry-run          # only show what it would delete
```

30 days is the default; `--days` sets another number of days for everything
below.

- It deletes the projects no yard has used for 30 days, except its own: their
  images, profiles and workspaces' environments. A running yard uses its
  project all the time: it marks it every hour. To keep one you don't work on,
  start its yard once in a while.
- It deletes old generations of every project's profiles, not only of the
  container's own: those replaced more than 30 days ago, or with
  `--old-generations` all of them. Current generations always stay.
- It deletes the environments of its own project's workspaces that are gone,
  such as deleted worktrees.
- Then it deletes the store paths nothing uses any more.

`--dry-run` takes the other options too. It shows the projects, workspaces and
old generations. The store paths it counts are only those unused already: the
real run also deletes those that only what it shows keeps.

To delete something sooner, delete it in `/nix/var/nix/profiles/yard`, which
has everything yard keeps in `/nix`, and run `yard clean`:

| To delete | Remove |
|---|---|
| a project: its image, profiles and environments, not its files | `<project>` |
| a workspace's environment, not its files | `<project>/workspaces/<path in ~/work>`, with `+` for `/` |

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
rm -r /nix/var/nix/profiles/yard/<project>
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
versions](docs/architecture.md#image-versions)). `yard status` shows the
release a yard runs.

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
   only what the current image and profiles use, and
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
| `yard clean [--days N] [--old-generations] [--dry-run]` | Delete from `/nix` what no yard has used for 30 days, or `N` |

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

In a checkout of this repository, `build` builds the image. It needs Nu and
Podman, which the repository's dev shell has: in `~/work` in a yard, direnv
loads it, as in any [workspace](#workspaces).

```nu
./build image  # build it, as localhost/yard:latest
./build test   # build it as yard:test, and test it
./build run    # build it as yard:test, and open a shell in it
```

`test` and `run` use a container with a `/nix` and a home of its own, which is
removed at the end. CI runs `./build test` on every push
(`.github/workflows/ci.yaml`).

Name `localhost/yard:latest` as a project's `image:` to use it, or with a
variable that defaults to a release, such as
`${YARD_IMAGE:-ghcr.io/hajdak/yard:1.2.3}`, set to it only where you want the
local build. A local build's release is `dev`.

To update the image's tools, update the lock file first, then build. As a path
(`path:.`), as Nix can't open a SHA-256 Git repository such as this one:

```nu
nix flake update --flake path:.  # the latest nixpkgs
./build test
```

The build fails with a message if the nixpkgs revision has no statically
linked Nix in the binary cache (see [Static
Nix](docs/architecture.md#static-nix)): wait for the next `nixos-unstable`, or
pin `flake.lock` back.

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
