<h3 align="center">
  <img src="docs/logo.svg" alt="" width="160">
  <br />
  Yard
</h3>

<p align="center">
  Development containers you and your coding agents can live in.
  <br />
  <a href="#about">About</a>
  ·
  <a href="#getting-started">Getting started</a>
  ·
  <a href="#everyday-use">Everyday use</a>
  ·
  <a href="#advanced-use">Advanced use</a>
  ·
  <a href="#reference">Reference</a>
  ·
  <a href="docs/architecture.md">Architecture</a>
  ·
  <a href="#developing-yard">Developing</a>
</p>

## About

Yard gives each of your projects a container to work in, for days at a time.
Connect over SSH or as a Dev Container, and the project's SDKs, your own tools
and your coding agents are there, in the versions you chose.

- **Reproducible.** Every commit pins its dependencies in a lock file. Go back
  to any commit in a project's history, and build it with the exact ones it had
  back then.
- **Declarative.** List the tools a project needs in one file. Yard downloads
  them and sets them up, on `PATH` and with the variables they need, such as
  `JAVA_HOME`. No install steps to follow.
- **Nothing to build.** One image serves every project. A project only adds a
  few short files, which say what tools it needs.
- **The same everywhere.** Lock files pin every tool, so your laptop, your
  colleague's and CI all run the same versions.
- **Your tools in every project.** Your shell setup, editor and coding agents
  come from your dotfiles. Update them in minutes, without a new image.
- **Made for parallel work.** Each worktree gets the tools its own branch asks
  for, so several agents can work side by side.
- **Light on disk.** Projects share one package store: what two of them use is
  downloaded and kept once.
- **Keeps your work.** Your files, history and tools survive restarts and
  upgrades.
- **Keeps to itself.** Everything in it runs without root, and it sees only
  the host files you share with it.

Yard is an OCI image, for arm64 and x86-64, usable with Podman, Docker and other
container engines. Its package management and reproducibility are based on
[Nix](https://nixos.org): you don't need Nix on your machine, nor to know much
of it, as the examples below are lists of packages to edit. Its shell and
scripting are based on [Nushell](https://www.nushell.sh), a functional, strongly
typed language, whose pipelines pass typed data instead of text.

## Getting started

In the examples, replace `<project>` with your project's name, `<port>` with a
free port, different for each project, and the `git@example.com` addresses with
those of your repositories.

The examples use Podman. With Docker, leave `userns_mode` and `security_opt` out
of `compose.yaml`: they're for Podman.

### Prepare your machine

Once per machine:

1. Install Podman, and Docker Compose, which `podman compose` runs. On macOS
   and Windows, also create and start a Podman machine.
2. Copy your public SSH key to `~/share/ssh`, where yards can read it. Copy it
   rather than link it, as a yard can't follow a link out of `~/share`:

   ```sh
   mkdir -p ~/share/ssh
   cp ~/.ssh/id_ed25519.pub ~/share/ssh/id_ed25519.pub
   ```

3. Create the volume for tools, which all yards share:

   ```sh
   podman volume create yard-nix
   ```

### Add yard to a project

Add these files to the root of the project's repository.

`compose.yaml` describes the container:

```yaml
name: <project>

services:
  yard:
    image: ghcr.io/hajdak/yard:2.0.0
    hostname: ${COMPOSE_PROJECT_NAME}-yard
    # dev as your user, and no SELinux separation, for the ~/share mount.
    userns_mode: keep-id:uid=1000,gid=1000
    security_opt:
      - label=disable
    environment:
      YARD_PROJECT_NAME: ${COMPOSE_PROJECT_NAME}
      YARD_PROJECT_REPO: git@example.com:<project>.git
      # Optional: your dotfiles, with your own tools.
      YARD_DOTFILES_REPO: git@example.com:dotfiles.git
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

`flake.nix` lists the project's SDKs (see [The project
flake](#the-project-flake)), and `.envrc` loads them in each checkout:

```sh
use flake
```

`.devcontainer.json` is for VS Code and other Dev Container clients:

```json
{
  "name": "<project>",
  "dockerComposeFile": "compose.yaml",
  "service": "yard",
  "workspaceFolder": "/home/dev/work/<project>",
  "remoteUser": "dev",
  "overrideCommand": false,
  "shutdownAction": "none"
}
```

Commit and push them: a yard works on its own clone of the repository.

### The project flake

`flake.nix` in the project names the tools the project needs, for everyone who
works on it and for CI. Edit the `sdks` list, and keep the rest:

<!-- example: project -->
```nix
{
  description = "The project's SDKs";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { nixpkgs, ... }:
    let
      forAllSystems =
        f:
        nixpkgs.lib.genAttrs [
          "aarch64-linux"
          "x86_64-linux"
        ] (system: f nixpkgs.legacyPackages.${system});

      # One list for both outputs below.
      sdks =
        pkgs: with pkgs; [
          # Rust
          cargo
          rustc
          gcc # Linker

          # JVM
          jdk_headless
          maven

          bun
        ];
    in
    {
      # On PATH everywhere in the yard, and in CI.
      packages = forAllSystems (pkgs: {
        project = pkgs.buildEnv {
          name = "yard-project";
          paths = sdks pkgs;
        };
      });

      # For each checkout and worktree, through .envrc, with the variables the
      # SDKs set, such as JAVA_HOME.
      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell { packages = sdks pkgs; };
      });
    };
}
```

Yard uses the names `project` and `default`, so keep them. Find packages at
[search.nixos.org](https://search.nixos.org/packages).

### The user flake

Your own tools, such as coding agents, an editor and a prompt, are in a flake
in your dotfiles, and so in every project's yard. It's optional: without it, a
yard has the project's SDKs and the basics.

Your dotfiles are a Git repository with the files of a home directory, on a
branch called `main`. Add `.config/yard/flake.nix`, and edit the lists:

<!-- example: user -->
```nix
{
  description = "My tools, in every project's yard";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Coding agents, updated daily.
    llm-agents.url = "github:numtide/llm-agents.nix";
  };

  outputs =
    { nixpkgs, llm-agents, ... }:
    let
      forAllSystems = nixpkgs.lib.genAttrs [
        "aarch64-linux"
        "x86_64-linux"
      ];
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          user = pkgs.buildEnv {
            name = "yard-user";
            paths =
              (with pkgs; [
                bat
                bubblewrap # Needed by Codex
                fd
                gh
                helix
                ripgrep
                starship
              ])
              ++ (with llm-agents.packages.${system}; [
                claude-code
                codex
              ]);
          };
        }
      );
    };
}
```

Yard uses the name `user`, so keep it.

The agents have a binary cache of their own. Add it as
`.config/nix/nix.conf`, also in the dotfiles, or they're built from source,
which takes long:

<!-- example: nix.conf -->
```
extra-substituters = https://cache.numtide.com?priority=50
extra-trusted-public-keys = niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g=
```

### Start and connect

1. Add the yard to `~/.ssh/config` on your machine. `ForwardAgent` lets Git in
   the yard use your keys:

   ```
   Host <project>-yard
       HostName localhost
       Port <port>
       User dev
       ForwardAgent yes
   ```

2. In the project, start the container, and connect:

   ```sh
   podman compose up -d
   ssh <project>-yard
   ```

3. In the yard, clone your dotfiles into `~` and the project into
   `~/work/<project>`, and install their tools:

   ```nu
   yard setup
   ```

   This is needed once per project. The first project on a machine downloads
   the most; the next ones reuse it.

4. The first install writes the lock files, `flake.lock` in the project and
   `~/.config/yard/flake.lock` in the dotfiles. Commit and push them, so
   everyone gets the same versions.

Reconnect to have the new tools in your shell setup, and you're ready to work.

Editors that work over SSH, such as Zed, connect to `<project>-yard` too. VS
Code and other Dev Container clients open the project's `.devcontainer.json`.

## Everyday use

### Start and stop

```sh
podman compose up -d    # start
podman compose stop     # stop
podman compose logs yard
```

Every start installs the tools the lock files name before it accepts
connections. If that fails, for example without network, the yard starts with
the tools it had: the log says why, and `yard install` tries again.

### Add a tool

Add it to the project's `flake.nix` if the project needs it, or else to your
own `~/.config/yard/flake.nix`, and install:

```nu
yard install
```

In a Git repository, Nix sees only the files Git tracks, so `git add` a new
`flake.nix` first. Commit and push the change. In another yard, `git pull`,
in the project or in `~`, and run `yard install` there.

### Update tools

```nu
yard update   # the latest versions, in both lock files
yard install  # install them
```

Both take `project` or `user` to act on one: `yard update user`, then `yard
install user`, gets the latest coding agents. Commit and push the changed
`flake.lock`.

To undo an update, put the old lock file back, and install again:

```nu
cd ~/work/<project>     # or ~/.config/yard
git restore flake.lock  # or git revert, if you committed it
yard install
```

### Work in several worktrees

A directory in `~/work` with an `.envrc` is a workspace: the project's main
checkout, and each of its worktrees. Entering one loads the tools its own
`flake.lock` pins, and leaving it unloads them. So a branch can try a newer SDK
while the others stay as they are.

```nu
cd ~/work/<project>
git worktree add ../<project>-feature
cd ../<project>-feature
```

The first time takes a moment, and so does a change to its flake. There's no
need for `direnv allow`; outside `~/work`, direnv loads nothing.

- **Coding agents:** start each from a shell in its worktree. It inherits the
  tools, and so do the commands it runs.
- **Zed:** set `"load_direnv": "direct"` in its settings.
- **VS Code:** install a direnv extension.
- **Single commands:** `direnv exec <directory> <command>`.

Everything else, such as a command run directly over SSH, gets the tools of
the main checkout.

### See what's installed

```nu
yard status                # this yard, and what's in the shared store
yard list                  # every tool, with its version
yard list | find git       # one of them
yard list workspaces       # the tools of each workspace
yard history               # what each install changed
```

In the yard's shell, `yard list` gives a table: `yard list | where name =~ git`.
So do the parts of `yard status`, such as `yard status projects`. Nu scripts get
them with `use /yard/bin/yard.nu`.

### Free disk space

Nothing is deleted automatically, as all yards share one store. Now and then:

```nu
yard clean --dry-run  # show what would go
yard clean            # delete it
```

It deletes what hasn't been used for 30 days: whole projects, whose yard
hasn't run, and old versions of tools. It also deletes the tools of this
project's worktrees that are gone. It never deletes your files, and what it
deletes is downloaded again when needed.

## Advanced use

### Set up CI

CI runs the same image and lock files as you do. Add `compose.ci.yaml`, which
replaces what only your machine has: the volumes and the SSH key.

<!-- example: compose.ci.yaml -->
```yaml
services:
  yard:
    environment:
      # Set by the CI system: a failed install then fails the run.
      CI: ${CI:-}
    userns_mode: !reset null
    security_opt: !reset []
    volumes: !override
      - .:/home/dev/work/${COMPOSE_PROJECT_NAME}
      - ${YARD_NIX_DIR:?set YARD_NIX_DIR to the directory for /nix}:/nix

volumes: !reset {}
```

And a workflow, here for GitHub Actions, in `.github/workflows/ci.yaml`. It
keeps `/nix` in the cache, so a run downloads only what changed. Replace
`cargo test` with your own commands:

<!-- example: ci.yaml -->
```yaml
name: CI

on:
  push:
    branches: [main]
  pull_request:

permissions:
  contents: read

jobs:
  test:
    runs-on: ubuntu-latest
    env:
      YARD_NIX_DIR: ${{ github.workspace }}-nix
    steps:
      - uses: actions/checkout@v7

      - name: Restore /nix
        id: nix
        uses: actions/cache/restore@v4
        with:
          path: ${{ env.YARD_NIX_DIR }}
          key: yard-nix-${{ runner.arch }}-${{ hashFiles('flake.lock') }}
          restore-keys: yard-nix-${{ runner.arch }}-

      # The yard runs as user 1000, the runner as another.
      - name: Hand the files to the yard
        run: |
          mkdir -p "$YARD_NIX_DIR"
          sudo chown -R 1000:1000 . "$YARD_NIX_DIR"

      - name: Test
        run: docker compose -f compose.yaml -f compose.ci.yaml run --rm -T yard cargo test

      # Keep only what the current lock file needs.
      - name: Clean /nix
        if: steps.nix.outputs.cache-hit != 'true'
        run: |
          docker compose -f compose.yaml -f compose.ci.yaml run --rm -T yard yard clean --old-generations
          sudo chown -R "$(id -u):$(id -g)" "$YARD_NIX_DIR"

      - name: Save /nix
        if: steps.nix.outputs.cache-hit != 'true'
        uses: actions/cache/save@v4
        with:
          path: ${{ env.YARD_NIX_DIR }}
          key: ${{ steps.nix.outputs.cache-primary-key }}
```

CI has no dotfiles, so it doesn't install `user`: what the project needs must
be in its own flake.

### Run containers from a yard

A project that needs containers, such as a database for its tests, uses the
host's Podman. Add `podman` and `docker-compose` to the project's `sdks`, and
Podman's socket to `compose.yaml`:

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

The `source` is the socket's path on Linux, or in the Podman machine on macOS
and Windows, and has your user's number there. To find it:

```sh
podman info --format '{{.Host.RemoteSocket.Path}}'
```

If it differs, set `PODMAN_SOCKET` to it, without `unix://`.

With the socket, a yard can start containers that mount any file Podman can
reach. Leave it out if the yard should stay apart from the host, or use [a
Podman machine that sees less](#limit-what-podman-can-reach).

### Give yards their own SSH key

With `ForwardAgent`, Git in a yard uses your machine's keys while you're
connected. For agents that push when you aren't, or for Dev Containers, create
a key for yards, and add its public half to your Git host:

```sh
ssh-keygen -t ed25519 -f ~/share/ssh/id_ed25519_yard
```

All yards link it as `~/.ssh/id_ed25519` when they start.

### Limit what Podman can reach

On macOS and Windows, the default Podman machine mounts your whole home
directory, so a container could mount any of it. Yard needs only `~/share`:

```sh
podman machine stop
podman machine init --volume "$HOME/share:$HOME/share" yard
podman machine start --update-connection yard
```

A new machine has no volumes: create `yard-nix` again.

### Run programs from outside Nix

Programs downloaded elsewhere, such as native npm modules and editor servers,
run as on other Linux distributions, with glibc, libstdc++, zlib and OpenSSL.
One that needs more says "cannot open shared object file": look for it in Nix
instead.

`~/.local/bin` is on `PATH`, after the project's tools and your own.

### Upgrade yard

Change the image's version in `compose.yaml`, and recreate the container:

```sh
podman compose up -d
```

| Tag | |
|---|---|
| `2.0.0` | Exactly this version. Recommended, as CI and everyone else use the same |
| `2` | The latest `2.x` |

A new major version, such as `3.0.0`, needs a change in projects: read what
changed first. Others don't. Projects can use different versions side by side.

### Clean up more, or sooner

```nu
yard clean --days 7           # what hasn't been used for 7 days
yard clean --old-generations  # every old version of tools, however recent
```

A program still running from an old version can break after
`--old-generations`, also in other yards: restart them.

Everything the shared store keeps for yards is in
`/nix/var/nix/profiles/yard`, a directory for each project. To remove a
project's tools, delete its directory, and run `yard clean`. Your files aren't
there.

A `result` link from `nix build` doesn't keep anything from being deleted by
another yard: use a flake's `project` or `user`.

### Start over

To install a project's tools from scratch, delete its directory in its yard,
and restart the container:

```nu
rm -r /nix/var/nix/profiles/yard/<project>
```

To delete all tools of all projects, remove every yard's container, with
`podman compose down` in each project, and then the volume. Your files are in
other volumes:

```sh
podman volume rm yard-nix
podman volume create yard-nix
```

## Reference

### Commands

`yard <command> --help` shows more. In the yard's shell, Tab completes commands
and flags.

| Command | |
|---|---|
| `yard setup` | Clone the dotfiles and the project, and install their tools |
| `yard install [project\|user]` | Install what the lock files name |
| `yard update [project\|user]` | Update the lock files |
| `yard status` | This yard, and what's in the shared store |
| `yard status [yard\|profiles\|projects\|workspaces]` | One part of it, as data in Nu |
| `yard list [image\|project\|user]` | Installed packages, with versions |
| `yard list workspaces` | The packages of each of the project's workspaces |
| `yard history [project\|user]` | What each install changed |
| `yard clean [--days N] [--old-generations] [--dry-run]` | Delete what no yard has used for 30 days, or `N` |

### Tools and their order

A tool that's in more than one place comes from the first:

| | Defined in | |
|---|---|---|
| `project` | `flake.nix` in the project | The project's SDKs. First, so they're the ones CI has too |
| `user` | `~/.config/yard/flake.nix` in the dotfiles | Your own tools |
| `~/.local/bin` | | What you install outside Nix |
| image | [`flake.nix`](flake.nix) in this repository | The basics: Nu, which is the login shell, bash, coreutils, git, OpenSSH, curl, direnv |

In a workspace, its environment comes before all of these.

### Environment variables

Set in `compose.yaml`:

| Variable | |
|---|---|
| `YARD_PROJECT_NAME` | The project's name, and its directory in `~/work`. Required |
| `YARD_PROJECT_REPO` | The repository `yard setup` clones. Required |
| `YARD_DOTFILES_REPO` | Your dotfiles' repository |
| `CONTAINER_HOST` | Podman's socket (see [Run containers from a yard](#run-containers-from-a-yard)) |
| `TZ` | The time zone, such as `Europe/Warsaw`. UTC without it |

### Volumes

| Volume | |
|---|---|
| `<project>-yard`, at `/home/dev` | The project's checkouts, your dotfiles and history. `podman compose down -v` deletes it |
| `yard-nix`, at `/nix` | The tools of all projects. No project's commands delete it |

### Terms

| Term | |
|---|---|
| Yard | A project's development container |
| Project | What a yard is for: a repository, checked out in `~/work/<project>` |
| Image | What yards run, the same for every project |
| Version | An image's number, such as `2.0.0`, or `dev` for a local build |
| Image hash | The hash of what's in an image, whatever its version |
| Profile | A set of tools on `PATH`: `project`, the project's, or `user`, your own |
| Generation | A profile as one install left it: the current one, or an old one |
| Workspace | A directory in `~/work` with an `.envrc`, such as a project's main checkout or a worktree |
| Environment | The tools and variables a workspace gets, from its own `flake.lock` |
| Root | A link that keeps a package and what it needs in `/nix`; the rest is deleted when cleaning up |

## Developing yard

How yard works inside, and why, is in
[docs/architecture.md](docs/architecture.md).

### Build and test the image

`build` needs Nu, Podman and Git. In a yard with [access to the host's
Podman](#run-containers-from-a-yard), a checkout in `~/work` has them, from its
dev shell.

```nu
./build image  # build it, as localhost/yard:latest
./build test   # build it as yard:test, and test it
./build run    # build it as yard:test, and open a shell in it
```

`test` and `run` use a container without volumes, so they don't touch your
store or home. CI runs `./build test` on every push.

Both containers have a small project and dotfiles of their own, from `test/`,
with `lua` and `hello`. Nothing is cloned yet, as on a new machine: in
`./build run`, start with `yard setup`. It needs the network, as do the tests.

To try a local build in a project, set its `image:` to
`localhost/yard:latest`.

### Update the image's tools

```nu
nix flake update
./build test
```

The build fails with a message if this nixpkgs has no [static
Nix](docs/architecture.md#static-nix) in the binary cache yet: wait for the
next one, or restore `flake.lock`.

### Release

Push a version tag:

```nu
git tag v2.0.0
git push origin v2.0.0
```

- **Major** (`3.0.0`): projects have to change something.
- **Minor** (`2.1.0`): something new.
- **Patch** (`2.0.1`): a fix, or newer packages.

GitHub Actions builds the image for both architectures and pushes it to
`ghcr.io/hajdak/yard` as `2.0.0`, `2.0`, `2` and `latest`. A pre-release, such
as `v2.1.0-rc.1`, is tagged only as itself.
