# Develop

How yard works inside, and why, is in [architecture.md](architecture.md).

## Build and test the image

`build` needs Nu, Podman and Git. In a yard with [access to the host's
Podman](../README.md#run-containers-from-a-yard), a checkout in `~/work`
has them, from its dev shell.

```nu
./build image  # build it, as localhost/yard:latest
./build test   # build it as yard:test, and test it
./build run    # build it as yard:test, and open a shell in it
```

`test` and `run` use a container without volumes, so they don't touch your
store or home. CI runs `./build test` on every push.

Both containers have a small project and dotfiles of their own, from `test/`,
with `lua` and `hello`. The tests also evaluate the README's example flakes,
which they find by the `<!-- example: … -->` comments. Nothing is
cloned yet, as on a new machine: in `./build run`, start with `yard setup`. It
needs the network, as do the tests.

To try a local build in a project, set its `image:` to
`localhost/yard:latest`.

## Update the image's tools

```nu
nix flake update
./build test
```

The build fails with a message if this nixpkgs has no [static
Nix](architecture.md#static-nix) in the binary cache yet: wait for the
next one, or restore `flake.lock`.

## Change the icon

The welcome shows `src/icon.png`, made from `docs/icon.svg`, a logo simple enough
for the height of one line. After a change, make it again:

```nu
nix run nixpkgs#resvg -- --height 64 docs/icon.svg src/icon.png
```

## Release

In [CHANGELOG.md](../CHANGELOG.md), rename `Unreleased` to the version and its
date, such as `2.0.0 (2026-12-31)`, commit, and push a version tag:

```nu
git tag v2.0.0
git push origin v2.0.0
```

- **Major** (`3.0.0`): projects have to change something.
- **Minor** (`2.1.0`): something new.
- **Patch** (`2.0.1`): a fix, or newer packages.

GitHub Actions tests the image, builds it for both architectures and pushes it to
`ghcr.io/hajdak/yard` as `2.0.0`, `2.0`, `2` and `latest`. A pre-release, such
as `v2.1.0-rc.1`, is tagged only as itself.

Then it makes a GitHub release with the version's section of the changelog, or
`Unreleased` for a pre-release. Without one, nothing is released.
