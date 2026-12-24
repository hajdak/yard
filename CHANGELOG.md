# Changelog

What changes for those who use yard. How it's released is in
[docs/develop.md](docs/develop.md#release).

## Unreleased

### Change in your projects

- `yard clean --all` is now `yard clean --old-generations`, in CI too.
- `yard list worktrees` is now `yard list workspaces`.

### New

- In the yard's shell, Tab completes yard's commands and flags, and they give
  tables to filter.
- `yard clean --dry-run` shows what would be deleted.
- The container's command, such as CI's, runs in the project's directory, with
  its environment.
- Every variable set in `compose.yaml` reaches SSH sessions.
- Workspaces can be outside `~/work`, after `direnv allow`.
- The welcome names the project, with yard's icon in terminals that show images.

### Fixed

- `yard clean` keeps the tools of a yard that has run for long without a restart.
- `yard setup` and `yard update` go on with the project if the dotfiles fail, and
  the other way round.

## 1.0.0 (2026-12-20)

The first release.
