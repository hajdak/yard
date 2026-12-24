# Architecture

How yard works inside, and why. How to use it is in [README.md](../README.md),
and so is [what its terms mean](../README.md#terms). How to build, test and
release it is in [develop.md](develop.md).

## Everything in /yard

Everything yard adds to the image is in `/yard`, so `ls -l /yard` shows the
state of a yard at a glance:

```
/yard/
├── bin/                # Nix, statically linked, and the yard scripts
├── direnv/             # direnv's configuration, for workspace environments
├── flake.nix           # this repository's, what the image package is built from
├── flake.lock
├── icon.png            # yard's icon, for the welcome of Nu sessions
├── nix/                # the image's /nix again, as hardlinks
└── packages/           # what the tools on PATH come from
    ├── image   → /nix/store/<hash>-yard-image
    ├── project → /nix/var/nix/profiles/yard/<project>/project/project
    └── user    → /nix/var/nix/profiles/yard/<project>/user/user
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

## Nix, the image package and two profiles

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
`/nix/var/nix/profiles/yard/<project>/<name>/<name>`, a directory per
project, as every project's yard shares one `/nix` (see [One Nix store for all
projects](#one-nix-store-for-all-projects)). The image doesn't know the
project, so `PATH` has them through links at the same path in every yard,
`/yard/packages/{project,user}`, which `yard-start` points at the
project's at every start. Each flake's `flake.lock` pins nixpkgs, so every
machine and CI run gets the same versions.

`user` is the same in every project, so its flake is in the dotfiles
repository rather than in each project. Updating the coding agents there never
touches a project's repository, nor the image. Each of the flake's inputs
keeps its own nixpkgs: the agents use llm-agents.nix's, which that project
builds, tests and caches them with, and the other tools `nixos-unstable`. The
store keeps once whatever the nixpkgs revisions, the one for `project`
included, have in common, so close revisions cost little extra space.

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

## How the image is built

In this repository, `src/` has the scripts and the configuration the image gets,
`flake.nix` its packages, and `Containerfile` puts them together. `build`
builds it, and tests it with `test/test`, which runs inside the container, on
the image's own Nu.

The container is one of a project like any other, in `test/`: a project with a
small SDK and a dev shell, and dotfiles with a small tool. `build` makes a Git
repository of each and copies them in, for `yard setup` to clone, so the checks
do what users do. Their flakes have the same only input as yard's, so they get
its `flake.lock` rather than lock files of their own to update.

The image is built from scratch: everything in it comes from the flake,
including Nix. `docker.io/nixos/nix` only provides a Nix to download with,
and none of its store ends up in the image.

1. The `bootstrap` stage, on `docker.io/nixos/nix`, gets the `nix`
   package from the binary cache only, never building it (see [Static
   Nix](#static-nix)), and copies the binary to `/yard/bin`. With it, it
   copies the closure of the `image` package into a separate store:
   what building it needed stays in that stage. It links
   `/yard/packages/image` to the package, whose store path has the image's
   hash (see [Image hash](#image-hash)), and makes `/yard/nix`,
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
4. The image copies in `icon.png`, `yard-shell.nu`, `direnv/` and, last, `yard.nu`,
   `yard` and `yard-start`, so changing them rebuilds only those layers, not the
   image package.

Each `yard` script runs at a different time: `yard-image` at the build, `yard-start`
when a container starts, and `yard` when you use it. They share the paths in
`yard-paths.nu`, and run on Nu from `/yard/packages/image`, which is also
`dev`'s login shell.

`yard`'s commands are in a module, `yard.nu`. Interactive Nu sessions load it, in
`yard-shell.nu`: Tab completes the commands and their flags, and `yard list`
and the parts of `yard status` give data to filter. They run in the session's own
process, so an edited `yard.nu` needs a new session. They're loaded after the
user's config, whose aliases and commands would replace those the module uses,
so it calls Nu's own as `%ls`, and programs as `^git`. The script `yard` runs the
same commands for everything else, such as Bash, SSH commands and `nu -c`, and
prints text.

`/etc/os-release` names the OS `yard`, not NixOS nor like any distribution:
tools that see those look for what a yard doesn't have, such as
`nixos-rebuild` or `apt-get`. Its `VERSION_ID` is the image's version, from
the `YARD_VERSION` build argument the release workflow passes, which tools
compare as a version number. The argument is declared just before
`provision`, so a new version reruns only that and what follows, not the
image package's layers. A local build has `dev`. Its `BUILD_ID` is the
image's hash, the package's, which differs between architectures and
tells local builds apart.

### Static Nix

Nix in `/yard/bin` is nixpkgs' `nixStatic`, from the same nixpkgs as the rest,
so it runs from outside `/nix`, which a volume hides. Hydra builds and caches
it, but it's not among the jobs a channel waits for: a nixpkgs revision it
failed for has none in the cache. The build gets it from the cache only
(`--max-jobs 0`), so it fails then, with a message, instead of building it and
a musl toolchain, which takes long.

## Container start

The entrypoint, `nix shell /yard/packages/image --command yard-start
entrypoint`, first copies what `/nix` lacks of the image package (see [Image
hash](#image-hash)). Then `yard-start entrypoint` sets the container
up for its project, from its environment, which has to name one:

1. creates `~/work/<project>`;
2. links `project` and `user` in `/yard/packages` to the project's profiles;
3. adds a root for the image package to the project's directory in `/nix`, and
   marks the project as used, for `yard clean`;
4. installs the profiles: a failure is reported and the container starts
   anyway, except in CI;
5. links the SSH keys from `~/share/ssh`, without overwriting real key files,
   and creates sshd's host key in the home volume, once, so the yard keeps its
   identity across image rebuilds;
6. writes `/etc/environment` and sshd's configuration;
7. runs the container's command in the project's directory. By default it's
   `yard-start command`: sshd in the foreground, as `dev` on port 2222, and in
   the background it marks the project as used every minute. Any other, such as
   CI's, gets the project's [environment](#workspace-environments), but for
   yard's own, which don't need it.

The install comes before sshd starts, so connections wait for it rather than
getting a session with the profiles of before. The `YARD_*` variables are
fixed when the container is created, so this runs at every start and isn't a
command.

### The environment of sessions

The container's environment (`PATH`, the `YARD_*` variables, `NIX_LD`, `LANG`,
`TZ`, `TERMINFO_DIRS`, `DIRENV_CONFIG`, and what a project's `compose.yaml` adds)
is what `podman exec` and Dev Containers get. Not everything inherits it, so
`yard-start entrypoint` writes it to `/etc/environment` too, without what
belongs to a process or a session, such as `HOME` and `TERM`:

- sshd passes it to SSH sessions with `SetEnv`;
- tools such as Rex read `/etc/environment` for SSH remotes, and see only
  that and `PATH`;
- Nu sessions read it with `yard-shell.nu`, in Nu's vendor autoload directory,
  which Nu loads after the user's config. It only adds the variables that
  aren't set and the `PATH` entries that are missing, so a session with a
  cleared environment gets them too, and one that set its own keeps them.

### PATH

`PATH` has the profiles, `project`, then `user`, then `~/.local/bin`, then
`/yard/packages/image`, then `/yard/bin`, with Nix, then `/usr/bin` and
`/bin`, with only the links into `/yard/packages/image`. `/bin/sh` is bash
from `/yard/packages/image`.

`project` comes first, so its pinned SDKs win over the same tools in `user`,
which CI doesn't install: a tool that works locally is the one CI gets.
`~/.local/bin` comes after both profiles, so it can't hide their tools; it
still comes before the image's.

## One Nix store for all projects

All yards on a machine share the `yard-nix` volume, so a store path two
projects use, such as the same nixpkgs' bash or JDK, is downloaded and stored
once. Each project's profiles have a directory of their own,
`/nix/var/nix/profiles/yard/<project>`, and every container sees all
of them. A new project's yard installs its own profiles, downloading only the
store paths that aren't there yet. Two containers can install at the same
time, as Nix locks the store. Nix's cache (`/nix/cache`, `NIX_CACHE_HOME`) is
in the volume too, so evaluation results and downloaded flake sources are
shared. `yard clean` deletes it once it's over 1 GB: Nix downloads again what it
needs.

Nix runs single-user as `dev`, without a daemon and without root: `dev` owns
`/nix`.

Garbage collection is shared too, so it's left to `yard clean`, run by hand.
Every root that keeps something must be in `/nix`, which all yards see: a
root in a home volume, which other yards don't see, wouldn't keep anything
from their collection. So everything has its roots in one directory in `/nix`,
with a directory for each project:

```
/nix/var/nix/profiles/yard/
└── <project>/                      # its time: when a yard last used it
    ├── image/
    │   └── <version>               → /nix/store/<hash>-yard-image
    ├── project/
    │   ├── project                 → project-<n>-link
    │   └── project-<n>-link        → /nix/store/<hash>-yard-project
    ├── user/
    │   ├── user                    → user-<n>-link
    │   └── user-<n>-link           → /nix/store/<hash>-yard-user
    └── workspaces/
        └── <path in ~/work>/       # with + for /
```

`yard clean` deletes a project's directory, with everything in it, by its
time, which its yard sets at every start and every minute while it runs. Each
profile has a directory of its own, so that deleting an old generation
doesn't change that time.

Each `-<n>-link` is a generation of a profile, and a root of its own. It's in
Nix's profiles directory, though not all of it is profiles, as Nix finds
roots there at any depth, and `nix-collect-garbage` old generations. Nix also
links some of these from `/nix/var/nix/gcroots/auto`, and removes those links
itself once what they point to is gone.

### Image hash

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

The package's store path has the image's hash. It's the package's own, such
as `b8mdbjp6by8cfcrxw6s9gs4bznnky14a`, and changes whenever `flake.nix` or
`flake.lock` changes anything in the package, and stays the same otherwise, so
two images built from the same flake have the same hash and share it, whatever
their versions. Each project's directory in `/nix/var/nix/profiles/yard`
has a root, `image/<version>`, for the one its yard last started with,
from which `yard status` shows both the version and the hash. An image no
project has there any more is deleted by the next `yard clean`; a yard that
starts from it again copies it in again.

So yards from different images run on one `/nix` side by side, each with its
own Nix, Nu, tools and `/bin/sh`, and an image never changes what another
yard runs. Nix's store database is shared, so the images' Nix must agree on
its format, as any Nix releases close to each other do.

## Workspace environments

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
`src/direnv/` in this repository), not the dotfiles':

- every `.envrc` under `~/work` is trusted, so a new worktree needs no
  `direnv allow`;
- outside `~/work`, `direnvrc` stops before the `.envrc` runs, even after
  `direnv allow`. What counts is where the `.envrc` is, not where direnv is
  called, so `direnv exec <workspace>` works from anywhere;
- each workspace's cache and GC roots are in the project's directory in
  `/nix/var/nix/profiles/yard`, as `workspaces/<path in ~/work>`,
  not in its `.direnv`: every project's yard shares `/nix`, but not homes, and
  would collect what a root in another home keeps. They're per project, as
  homes of different projects can have the same path. The name has `+` for
  `/`, such as `gym+docs` for `~/work/gym/docs`, and `%2B` and `%25` for a `+`
  or `%` in the path itself, so `yard clean` can read the path back and delete
  those whose workspace is gone. Every load sets its time, which `yard
  status` shows.

`yard list workspaces` reads the project's directories there. A directory's
packages are the `nativeBuildInputs` of nix-direnv's cached environment: the
dev shell's `packages`, without what the standard environment adds to `PATH`.

nix-direnv uses the Nix on `PATH`, `/yard/bin/nix`. nixpkgs' package also
names a fallback Nix, which would add nixpkgs' own Nix to the image, so the
image's points at `/yard/bin/nix` too.

## nix-ld

A binary built for other distributions asks for the standard loader,
`/lib/ld-linux-aarch64.so.1` or `/lib64/ld-linux-x86-64.so.2`. There, the
image links nix-ld, which runs it with glibc's loader and the libraries in
`/yard/packages/image/share/nix-ld/lib` (`NIX_LD`, `NIX_LD_LIBRARY_PATH`),
laid out as NixOS's `programs.nix-ld` does: libstdc++, zlib and OpenSSL. Those
are already in the image for its own tools, so they cost only links.

## Terminals and time zones

`TERMINFO_DIRS` points at the image's terminal descriptions: ncurses' own, and
Ghostty's (`xterm-ghostty`), which ncurses may lack, from Ghostty's
`terminfo` output only, not the application. Programs that draw on the
screen, such as `less` and `top`, need the description of the terminal you
connect from.

The welcome of Nu sessions shows yard's icon with the [Kitty graphics
protocol](https://sw.kovidgoyal.net/kitty/graphics-protocol/), so it needs no
font. Only in terminals known to support it, by `TERM_PROGRAM` or `TERM`: Nu's `term
query` could ask the terminal, but waits forever for one that doesn't answer.
SSH passes only `TERM` by itself, so sshd accepts `TERM_PROGRAM` too
(`AcceptEnv`), from clients that send it.

`tzdata` is linked as `/usr/share/zoneinfo`, where glibc, Go, Rust and Python
look for time zones, so `TZ` needs nothing else. `LANG` is `C.UTF-8`, which
glibc has built in.

## CI

`CI=true` changes only what a failure does: a failed install fails the
container's start, so a run never passes on an older profile from the cached
`/nix`. Everything else, the image, the start and the lock files, is the same
as in development.
