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
./test.sh yard:test  # extend it with what you change
podman rmi yard:test
```

`podman` is the host's: copy files in with `podman cp`, as it can't mount them
from a yard.
