# Yard

- Follow [README.md](README.md) and
  [docs/architecture.md](docs/architecture.md), use their terms, and update
  them and [docs/develop.md](docs/develop.md) with the code.
- Group constants, functions and commands logically, helpers after what uses
  them.
- Use the latest Nushell conventions and features of the version `flake.lock`
  pins. Check with `help <command>`, not from memory.
- Add what changes for users to `Unreleased` in [CHANGELOG.md](CHANGELOG.md).

## Testing

Never test on the shared `/nix`, above all not `yard clean`: `./build test`
tests the image in a container of its own. Add checks for what you change to
`test/test`. To try something by hand: `./build run [command]`.
