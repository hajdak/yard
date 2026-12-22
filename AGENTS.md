# Yard

- Follow [README.md](README.md) and
  [docs/architecture.md](docs/architecture.md), use their terms, and update
  them with the code.
- Group constants, functions and commands logically, helpers after what uses
  them.
- Use the latest Nushell conventions and features of the version `flake.lock`
  pins. Check with `help <command>`, not from memory.

## Testing

Never test on the shared `/nix`, above all not `yard clean`. Use a container
without volumes:

```sh
nu -c 'nu-check --debug yard'  # each changed script
podman build -t yard:test .
podman run --rm -e YARD_PROJECT_NAME=test -e YARD_PROJECT_REPO=none yard:test yard status
podman rmi yard:test
```

Without a command, the container must log `Server listening`. `podman` is the
host's: copy files in with `podman cp`, as it can't mount them from a yard.
