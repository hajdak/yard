# Yard

Yard is a development container for a project, built on
[Nix](https://nixos.org). One image, built from this repository's
`Containerfile`, serves both local development and CI, and is the same for
every project: the container's environment names the project when it starts.
A project uses it from its own `compose.yaml` (see [Using yard in a
project](#using-yard-in-a-project)).

The image is built from scratch: everything in it comes from Nix flakes,
including Nix, Nu, bash, git and sshd, and what the base layout links to
(`/bin/sh`, `/usr/bin/env`, CA certificates, and a loader at the standard
path, so binaries built for other Linux distributions run).
`docker.io/nixos/nix` only provides a Nix to download with, and none of its
store ends up in the image.

Examples below use `<project>` for the project name (`name:` in the project's
`compose.yaml`) and `<port>` for the SSH port the project's `compose.yaml`
publishes.

## Everything in /yard

Everything yard adds to the image is in `/yard`, so `ls -l /yard` shows the
state of a yard at a glance, and `yard status` in more detail (see [Yard
status](#yard-status)):

```
/yard/
├── bin/                # Nix, statically linked, and the yard scripts
├── direnv/             # direnv's configuration, for worktree environments
├── flake.nix           # this repository's, what the image package is built from
├── flake.lock
├── image    → /nix/store/<version>-yard-image
├── nix/                # the image's /nix again, as hardlinks
└── profiles/
    ├── project → /nix/var/nix/profiles/<project>/project
    └── user    → /nix/var/nix/profiles/<project>/user
```

Only what other programs look for at standard paths is outside it: `/etc`
(`passwd`, `group`, `nsswitch.conf`, `os-release`, `nix/nix.conf`,
`environment`, CA certificates, `services`, `protocols`), `/bin/sh`,
`/usr/bin/env`, `/usr/share/zoneinfo`, the loader, all generated, most of them
links into `/yard/image`, and Nu's `/usr/share/nushell/vendor/autoload/yard.nu`.

## Tools: Nix, the image package and two Nix profiles

Each comes from a package of the same name in a flake:

| | Flake | Content |
|---|---|---|
| `nix` | `flake.nix` (yard) | Nix, statically linked (`nixStatic`): `/yard/bin/nix`, outside `/nix`, so it runs before anything is in a `/nix` volume |
| `image` | `flake.nix` (yard) | Everything else the image is made of: Nu, CA certificates, [nix-ld](https://github.com/nix-community/nix-ld), and the container's tools: bash, coreutils, git, OpenSSH, curl and the like. Fixed by the image: `/yard/image` |
| `project` | `flake.nix` (project) | The project's SDKs, such as Rust, the JDK with Maven, and Bun |
| `user` | `~/.config/yard/flake.nix`, in the dotfiles | Coding agents (from [llm-agents.nix](https://github.com/numtide/llm-agents.nix)) and tools used interactively, such as Yazi and ripgrep |

`project` and `user` are Nix profiles, installed at every start, in
`/nix/var/nix/profiles/<project>/<name>`, a directory per project, as every
project's yard shares one `/nix` (see [One Nix store for all
projects](#one-nix-store-for-all-projects)). The image doesn't know the
project, so `PATH` has them through links at the same path in every yard,
`/yard/profiles/{project,user}`, which `yard entrypoint` points at the project's at
every start. Each flake's `flake.lock` pins nixpkgs, so every machine and CI
run gets the same versions.

`user` is the same in every project, so its flake is in the dotfiles
repository rather than in each project. The coding agents are updated there
once for all projects, and the daily updates never touch a project's
repository or image build. Each of the flake's inputs keeps its own nixpkgs:
the agents use llm-agents.nix's, which that project builds, tests and caches
them with, and the other tools `nixos-unstable`. The agents come from its
binary cache (`cache.numtide.com`), the rest from `cache.nixos.org`. That cache
is set in `~/.config/nix/nix.conf`, also in the dotfiles: Nix reads it after
`/etc/nix/nix.conf`, and as it runs as `dev` without a daemon, every setting
in it applies. The store keeps once whatever the nixpkgs revisions, the one
for `project` included, have in common, so close revisions cost little extra
space.

### How the image is built

1. The `bootstrap` stage, on `docker.io/nixos/nix`, gets the `nix`
   package from the binary cache only, never building it (see [Static
   Nix](#static-nix)), and copies the binary to `/yard/bin`. With it, it
   copies the closure of the `image` package into a separate store:
   what building it needed stays in that stage. It links `/yard/image` to the
   package, whose store path is the image's version (see [Image
   versions](#image-versions)), and makes `/yard/nix`, the same store again,
   as hardlinks.
2. The image starts from `scratch` and copies in `/nix` and `/yard/nix`, in
   one layer, so they take the space of one, owned by `dev`; then `/yard`,
   with Nix, `flake.nix` and `flake.lock` and the `yard` scripts.
3. `yard-image provision` runs as root with Nu from `/yard/image`, in exec
   form, as there is no shell before it. It links the base layout into
   `/yard/image` (`/bin/sh`, `/usr/bin/env`, the loader, `/etc/ssl/certs`,
   `/etc/services`, `/etc/protocols`, `/usr/share/zoneinfo`), creates `/tmp`,
   `/root` and `dev`'s directories, and writes `/etc/passwd`, `/etc/group` with `dev`,
   `/etc/nsswitch.conf`, `/etc/os-release` (with the image's version as
   `BUILD_ID`) and `/etc/nix/nix.conf`. It creates
   `/etc/environment` and `/yard/profiles` owned by `dev`, for `yard entrypoint` to
   fill at every start. Nothing in the image depends on a project.

At every start, the entrypoint, `nix shell /yard/image --command yard
entrypoint`, copies what `/nix` lacks of the image package (see [Image
versions](#image-versions)). Then `yard entrypoint` sets the container up
for its project, from its environment: `YARD_PROJECT_NAME` and `YARD_PROJECT_REPO`
(required; without them the container doesn't start), and
`YARD_DOTFILES_REPO`, which the project's `compose.yaml` sets. It creates
`~/work/<project>`, links the project's profiles, marks the image version and
the project as used (for `yard clean`), installs the profiles, and writes
`/etc/environment` with the container's environment (`PATH`, the `YARD_*`
variables and the like), for what doesn't inherit it. Tools such as Rex read
it for SSH remotes, and `yard entrypoint` also passes it to SSH sessions with
sshd's `SetEnv`. Nu sessions read it too, with `yard.nu`, which the image
has in `/usr/share/nushell/vendor/autoload`, so Nu loads it after the user's
config: it only adds the variables that aren't set and the `PATH` entries
that are missing, so a session with a cleared environment gets them too.

The `yard` scripts run on Nu from `/yard/image`, which is also `dev`'s login
shell.

`yard-image` holds what the build runs, `provision`, and the paths both
scripts share; `yard` everything the container runs: `init`, `install`,
`clean`, `status`, `update` and the like. The image copies `yard` last, so
changing it rebuilds only that layer.

`PATH` has the profiles, `project`, then `user`, then `~/.local/bin`, then
`/yard/image`, then `/yard/bin`, with Nix, then `/usr/bin` and `/bin`, with
only the links into `/yard/image`. `/bin/sh` is bash from `/yard/image`.
`project` comes first, so its pinned SDKs win over the same tools in `user`,
which CI doesn't install: a tool that works locally is the one CI gets.
`~/.local/bin`, where tools installed outside Nix go (`npm -g`, `pip
--user`, self-updating agents), comes after both profiles, so it can't hide
their tools; it still comes before the image's.

`/yard/flake.nix` and `flake.lock` are what the image package was built from,
as `/etc/nixos` is for NixOS. Like the rest of the image they're fixed by the
build: change this repository and rebuild. `nix build path:/yard#image` builds the
same package again.

A binary downloaded outside Nix, such as a native npm module or an editor
server, runs with nix-ld, linked as the standard loader
(`/lib/ld-linux-aarch64.so.1` or `/lib64/ld-linux-x86-64.so.2`): it loads
glibc and the libraries in `/yard/image/share/nix-ld/lib`
(`NIX_LD`, `NIX_LD_LIBRARY_PATH`), libstdc++, zlib and OpenSSL. One that needs a library
that isn't there reports it as "cannot open shared object file"; add its
package to `nixLdLibraries` in `flake.nix`.

Where the profiles come from:

| | `image` | `project` | `user` |
|---|---|---|---|
| Development | copied into the shared `/nix` volume at container start, if it isn't there; updated by rebuilding the image | at container start, into the shared `/nix` volume, once the project is cloned; an install failure leaves the profiles as they were | at container start, into the shared `/nix` volume, once the dotfiles are cloned |
| CI (`CI=true`) | copied into CI's cached `/nix` at container start, if it isn't there | at container start, into CI's cached `/nix`; an install failure fails the run | not installed: there are no dotfiles |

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

A new project's yard installs its own profiles, downloading only the store
paths that aren't there yet. Two containers can install at the same time, as
Nix locks the store.

Garbage collection is shared too, so it's left to `yard clean`, run by hand:

- It deletes the image versions and the projects' profiles that no yard has
  started with for 30 days, except its own (see [Image
  versions](#image-versions)). Every start marks its image version and
  project as used. A yard that runs longer than that without a restart can
  lose them: restart it. To keep a project's profiles anyway, start its yard
  once in a while.
- It deletes old generations of every project's profiles, not only of the
  container's own: those older than 30 days, or with `--all` all of them.
  Current generations always stay.
- It sees what other containers' running Nix commands use, but not what their
  other processes use. `yard clean --all` can delete an old generation another
  project's container still runs a program from, such as sshd; restart that
  container. Generations from the last 30 days, which plain `yard clean` keeps,
  aren't affected.
- It deletes the worktrees' environments (see [Worktree
  environments](#worktree-environments)) that no directory has loaded for 30
  days, and those of its own project's directories that are gone.
- A root outside `/nix`, such as a `result` link from `nix build`, is in a
  home volume other containers don't have, so their collection deletes what it
  keeps. `yard install` uses profiles, and direnv's environments are kept
  under `/nix/var/yard/direnv`, both in `/nix`.

### Image versions

Nix-built programs run only from `/nix/store`, and the `/nix` volume hides the
image's own `/nix`. So the image package, with Nu and what the base layout
links to, must be in the shared `/nix` too. The entrypoint puts it there: Nix
from `/yard/bin`, which needs nothing from `/nix`, runs `nix shell
/yard/image` with `/yard/nix` as its only substituter, which copies in what
`/nix` lacks of the package, and then runs `yard entrypoint`. `/yard/nix` is
the image's `/nix` again, under a path no volume hides, as hardlinks, so it
takes no space. Without a volume, or with one that has the package, nothing
is copied; that takes a moment. This works with any `/nix`: a named volume, a
bind mount such as CI's, or none.

The package's store path is the image's version: its hash, such as
`b8mdbjp6by8cfcrxw6s9gs4bznnky14a`, changes whenever anything in
`flake.nix` or `flake.lock` does, and stays the same otherwise, so two
images built from the same flake have the same version and share it. Each
version has its own root in `/nix/var/nix/gcroots/yard`, named by it, which
keeps it from `yard clean` until no yard has used it for 30 days. Every start
sets the root's time, so its time says when a yard last used it.

So yards from different images run on one `/nix` side by side, each with its
own Nix, Nu, tools and `/bin/sh`, and an image never changes what another
yard runs. Nix's store database is shared, so the versions' Nix must agree on
its format, as any Nix releases close to each other do.

### Static Nix

Nix in `/yard/bin` is nixpkgs' `nixStatic`, from the same nixpkgs as the rest.
Hydra builds and caches it, but it's not among the jobs a channel waits for:
a nixpkgs revision it failed for has none in the cache. The build gets it from
the cache only (`--max-jobs 0`), so it fails then, with a message, instead of
building it with a musl toolchain for an hour or more. Wait for the next
`nixos-unstable`, or pin `flake.lock` back.

### Building and releasing

To update the image's tools, in a checkout of this repository:

```nu
nix flake update   # the latest nixpkgs
```

Build the image locally, as `localhost/yard:latest`, which projects use by
default (see [Using yard in a project](#using-yard-in-a-project)):

```nu
podman build -t yard .
```

Then recreate a project's container (`podman compose up -d`): the new version
comes into `/nix` on that start. Each project runs the image it names, so
until its container is recreated it runs its own version.

A tag pushed to GitHub releases the image: `.github/workflows/release.yaml`
builds it for `linux/arm64` and `linux/amd64`, each on a runner of its own
architecture, and pushes it to `ghcr.io/hajdak/yard:<tag>`:

```nu
git tag v1.0.0
git push origin v1.0.0
```

### Worktree environments

The `project` profile is what the main checkout, `~/work/<project>`, pins:
it's on `PATH` everywhere. A worktree on another branch can pin other tools
in its own `flake.lock`, so each checkout also gets its own environment, from
its project flake's dev shell, with [direnv](https://direnv.net) and
[nix-direnv](https://github.com/nix-community/nix-direnv): a project's
`.envrc` says `use flake`. Entering the directory loads the shell's tools in
front of `PATH`, and the variables its packages set, such as `JAVA_HOME` or
`PKG_CONFIG_PATH`; leaving it unloads them. nix-direnv keeps each one until
the directory's `flake.nix` or `flake.lock` changes, so only the first time
takes a moment.

Only the project has a dev shell: the image and `user` are the same in every
worktree, and their profiles are on `PATH`.

direnv's configuration is yard's, in `/yard/direnv` (`DIRENV_CONFIG`, from
`direnv/` in this repository), not the dotfiles':

- every `.envrc` under `~/work` is trusted, so a new worktree needs no
  `direnv allow`;
- each directory's cache and GC roots are under `/nix/var/yard/direnv/<project>`,
  not in its `.direnv`: every project's yard shares `/nix`, but not homes, and
  would collect what a root in another home keeps. `yard clean` deletes those
  no directory has loaded for 30 days.

How each tool gets a worktree's environment:

- Interactive Nu, over SSH or in Rex: `yard.nu` runs direnv before each
  prompt.
- Zed over SSH: its own direnv support, with `"load_direnv": "direct"` in its
  settings.
- VS Code and other Dev Container clients: a direnv extension.
- Coding agents: started from a shell in the worktree, they inherit its
  environment, and so do the commands they run. One agent per worktree.
- Other commands: `direnv exec <directory> <command>`.

Everything else, such as non-interactive SSH commands, has the profiles.

### Yard status

`yard status` shows the state of the yard and of the `/nix` it shares:

- this yard's image version, and the nixpkgs revision its `flake.lock` pins;
- the project, its repository, and whether its flake is there yet;
- its profiles: the current generation, when it was installed and its store
  path;
- the image versions in `/nix`, when a yard last used each and whether it's
  this yard's;
- the projects in `/nix`, when their yard last started, and their profiles.

What `yard clean` would delete is what's listed as last used more than 30
days ago and isn't this yard's.

### What's installed

`yard list` shows the packages of the image and of both profiles, with their
versions, and `yard list image`, `yard list project` or `yard list user` those
of one. They're what each one's store path links to, so what's installed now,
not what a newer lock file would install. It's a table, which Nu can filter:

```nu
yard list | where name =~ git
```

### SSH and Dev Container access

There are two ways to work in the same container:

- **SSH:** connect to `<port>` on `localhost` (see [SSH authentication to
  container](#ssh-authentication-to-container)). Agent forwarding makes your
  host's keys available inside. sshd runs as `dev` on port 2222 inside the
  container, so no root or sudo is needed.
- **Dev Container:** the project's `.devcontainer.json` points VS Code and other
  Dev Container clients at the `yard` service in `compose.yaml`.

### Quick tool updates

Tools such as coding agents release new versions often. Every container
start sets the profiles to what `~/work/<project>/flake.lock` and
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
generations: `yard history` (or `yard history project` or `yard history user`)
shows what each install changed, such as `git: 2.50.1 → 2.51.0`, and
`nix profile rollback --profile /nix/var/nix/profiles/<project>/<name>`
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

The whole setup is defined in the project's `compose.yaml`, so starting it is
a single command:

```nu
podman compose up -d
```

### CI with a cached /nix

CI runs the same image as development, and installs `project` at container
start the same way, into a `/nix` that CI keeps in its cache between runs, so
a run downloads only what the cached `/nix` doesn't have. `compose.ci.yaml`
passes `CI` into the container (`true` on CI systems such as GitHub Actions),
so a failed install fails the run instead of leaving an older profile from the
cached `/nix`, and tools in the container see they run in CI. It replaces
the host mounts and both volumes with the checked-out sources and `/nix` from
the directory `YARD_NIX_DIR`. The image's version is copied into it at
start, if it isn't there yet, as into any `/nix`. Only what's missing is
copied.

`.github/workflows/ci.yaml`:

1. restores `/nix` from the cache, keyed on the project's `flake.lock`; after
   a lock change it restores the latest `/nix` instead, so only what changed
   is downloaded;
2. gets the yard image and runs the project's commands in it;
3. if the locks changed, runs `yard clean --all`, so `/nix` keeps only what the
   current profiles use and the image versions of the last 30 days, and
   saves it under the new key.

The cache stores `/nix` as one archive, so every run restores the whole of
it, and a run with new locks saves the whole of it again. To run it locally:

```nu
YARD_NIX_DIR=<dir> docker compose -f compose.yaml -f compose.ci.yaml run --rm -T yard <command>
```

`<dir>` must belong to uid 1000, `dev` in the container.

### Same setup locally and on CI

Local development and CI use the same image, the same `yard` scripts, the
same start (`yard entrypoint` installs `project`) and the same `flake.nix` and
`flake.lock`. A tool version that works locally is exactly what CI gets.

### Using yard in a project

The image holds nothing specific to a project. Each project describes the
rest in files at its root:

- `flake.nix` and `flake.lock`: the `project` package, with the project's
  SDKs, and `devShells.default`, a dev shell with the same packages, for
  [worktree environments](#worktree-environments): one list for both. The
  tools every yard needs, sshd included, are in the image.
- `.envrc`: `use flake`, the dev shell for direnv.
- For a project that runs containers, such as Testcontainers or a database
  from a compose file, on the host's Podman: `podman` and `docker-compose`
  (for `podman compose`) in its flake, the host's Podman socket mounted by its
  `compose.yaml`, and `CONTAINER_HOST` pointing at it in its `environment`.
- `compose.yaml`, `compose.ci.yaml` and `.devcontainer.json`: the image, the
  project name, repository URL and SSH port (each project needs its own port
  to run alongside others). `compose.yaml` names the project in the
  container's `environment`; `compose.ci.yaml` only changes the mounts and the
  mode.

`compose.yaml` names the image with `YARD_IMAGE`, by default the local build,
`localhost/yard:latest` (see [Building and releasing](#building-and-releasing)):

```yaml
services:
  yard:
    image: ${YARD_IMAGE:-localhost/yard:latest}
```

Set `YARD_IMAGE` to a release, such as `ghcr.io/hajdak/yard:v1.0.0`, to use
that instead, or make it the default.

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

Build the yard image (see [Building and releasing](#building-and-releasing)),
then, in the project, start the container:

```nu
podman build -t yard ~/work/yard
podman compose up -d
```

On the first start of a project, `~/work/<project>` is empty: the image has
no project, so there's no `project` profile to install yet, and the container
starts with only the image's tools, sshd and git among them.

Connect with `ssh <project>-yard` or as a Dev Container, and clone the
dotfiles into `~` and the project into `~/work/<project>`. Each clone that
succeeds is followed by installing the profile from its flake: `user` from
the dotfiles, `project` from the project. A repository that's already there
is skipped.

```nu
yard setup
```

This is needed once per home volume. Both repositories use SSH URLs, so it
needs a forwarded agent or the optional key above. Installing `project` takes
a few minutes for the first project on a machine (a few GB of downloads),
less for the next ones, which reuse what the store has.

From then on, every start installs the profiles from the flakes' lock files
before it starts the SSH server, so SSH and Dev Container connections wait
for it; check progress with `podman compose logs -f yard`. If the install
fails, for example without network, the log shows the errors, and the
container starts as usual with the profiles as they were. Fix the cause and
run `yard install`, or restart the container.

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
