# Working on yard

Yard is a development container built on Nix. Its scripts are in Nushell.

## Before a change

- Read [README.md](README.md), how yard is used, and
  [ARCHITECTURE.md](ARCHITECTURE.md), how it works and why. Follow both. If a
  change contradicts them, say so before making it.
- Use the terms as the README's [Terms](README.md#terms) define them, in code,
  output and docs.
- Update both files, the comments and the commands' help together with the
  code.

## Code

- Each script runs at a different time: `yard-image` when the image is built,
  `yard-start` when a container starts, `yard` when someone uses it, and
  `yard-shell.nu` in every interactive Nu session. `yard-paths.nu` has only
  the paths the first three share: a change there reruns `yard-image
  provision` in the build.
- Group constants, functions and commands logically: constants first, commands
  in the order of the README's [Commands](README.md#commands), each helper
  after what uses it, and related functions, such as `images` and
  `unused-images`, next to each other.
- Comments say why, not what. The one above a command is also its `--help`.

## Nushell

- Use current Nushell conventions and features, those of the version
  `flake.lock` pins: `nu --version` in a yard of that image. Nushell changes
  often, so check with `help <command>` rather than from memory.
- Prefer Nu's own commands to external ones that do the same. Use `^` only
  where Nu has a command of the same name and the external one is needed.
- Give functions input and output types.

## Testing

Never test on the `/nix` of the yard you're in: every project shares it, and
`yard clean` and `nix-collect-garbage` delete from it. Test in a container
without volumes, which has a `/nix` of its own.

1. Check the syntax of what changed:

   ```sh
   nu -c 'nu-check --debug yard'  # also yard-start, yard-image, yard-shell.nu
   bash -n direnv/direnvrc
   ```

2. Build the image, under a tag of its own. After a change to `yard` or
   `yard-start` only the last layer is built again:

   ```sh
   podman build -t yard:test .
   ```

3. Run what changed. The container is set up as at any start, then runs the
   command, and `yard clean` is safe in it:

   ```sh
   podman run --rm -e YARD_PROJECT_NAME=probe -e YARD_PROJECT_REPO=none \
     yard:test yard status
   ```

   To test old roots, set their time in it with `touch -h -d '40 days ago'`.

4. After a change to `Containerfile`, `yard-image` or `yard-start`, also start
   it with its default command: the log must end with `Server listening`.

   ```sh
   podman run -d --name yard-test -e YARD_PROJECT_NAME=probe \
     -e YARD_PROJECT_REPO=none yard:test
   podman logs -f yard-test
   ```

5. Remove what you made: `podman rm -f yard-test; podman rmi yard:test`.

In a yard, `podman` is the host's: it can't mount the yard's files, so copy
them into a container with `podman cp`.
