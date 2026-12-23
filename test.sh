#!/usr/bin/env bash
# Tests a built image in a container without volumes, so on a /nix of its own:
# the scripts' syntax, a start, an SSH login, and the yard commands that need
# no network. CI runs it on every push (.github/workflows/ci.yaml).
#
# Usage: ./test.sh [image]
#   image: yard:test by default. ENGINE=docker for Docker instead of Podman.
set -euo pipefail

image=${1:-yard:test}
engine=${ENGINE:-podman}
name=yard-test-$$
failed=0

# In bash in the container, as dev, in its environment.
in_yard() { "$engine" exec -i "$name" bash -euo pipefail -c "$1"; }

# check <what> <script>: whether the script succeeds in the container.
check() {
  local output
  if output=$(in_yard "$2" 2>&1); then
    echo "ok      $1"
  else
    echo "FAILED  $1"
    printf '%s\n' "$output" | sed 's/^/        /'
    failed=1
  fi
}

trap '"$engine" rm -f "$name" >/dev/null 2>&1' EXIT
"$engine" run -d --name "$name" \
  -e YARD_PROJECT_NAME=test -e YARD_PROJECT_REPO=none "$image" >/dev/null
for _ in $(seq 60); do
  log=$("$engine" logs "$name" 2>&1)
  [[ $log == *'Server listening'* ]] && break
  sleep 0.5
done
if [[ $log != *'Server listening'* ]]; then
  echo "FAILED  start"
  printf '%s\n' "$log"
  exit 1
fi
echo "ok      start"

check 'syntax' '
  for script in /yard/bin/{yard,yard-start,yard-image,yard-paths.nu} \
      /usr/share/nushell/vendor/autoload/yard-shell.nu; do
    [ "$(nu -c "nu-check --debug $script")" = true ] || { echo "$script"; exit 1; }
  done
  bash -n /yard/direnv/direnvrc'

check 'SSH login, with the environment of the yard' '
  mkdir -p ~/share/ssh
  ssh-keygen -q -t ed25519 -N "" -f ~/share/ssh/id_ed25519
  output=$(ssh -p 2222 -i ~/share/ssh/id_ed25519 -o BatchMode=yes \
    -o StrictHostKeyChecking=no dev@localhost "yard status; print \$env.PATH")
  echo "$output"
  grep -q "/yard/packages/project/bin" <<< "$output"
  grep -q "project.*test" <<< "$output"'

check 'yard list image' 'yard list image | grep nushell'

check 'the start marks the project as used, and keeps the image' '
  cd /nix/var/nix/profiles/yard/test
  [ "$(readlink image)" = "$(readlink /yard/packages/image)" ]
  [ -z "$(find . -maxdepth 0 -mmin +5)" ]
  processes=$(ps -eo args)
  echo "$processes"
  grep -q "^/[^ ]*/sh -c while sleep" <<< "$processes"'

# Projects old and recent, by the time of their directory, and this one's
# workspaces, one of them gone.
check 'yard clean --dry-run deletes nothing' '
  roots=/nix/var/nix/profiles/yard
  mkdir -p ~/work/test/a+b $roots/{old,recent}/{user,workspaces/other} \
    $roots/test/workspaces/{test+a%2Bb,test+gone}
  touch ~/work/test/a+b/.envrc
  ln -s "$(readlink /yard/packages/image)" $roots/recent/image
  touch -d "40 days ago" $roots/{old,test,recent/workspaces/other}
  before=$(find $roots | sort)
  echo unused > /tmp/unused
  unused=$(nix-store --add /tmp/unused)
  output=$(yard clean --dry-run)
  echo "$output"
  [ "$(find $roots | sort)" = "$before" ]
  [ -e "$unused" ]
  [ "$(grep -c "Would delete" <<< "$output")" = 2 ]'

check 'yard clean deletes what is unused' '
  yard clean --old-generations
  cd /nix/var/nix/profiles/yard
  ls -d * */workspaces/*
  [ "$(echo *)" = "recent test" ]
  [ "$(echo */workspaces/*)" = "recent/workspaces/other test/workspaces/test+a%2Bb" ]
  yard status'

# A user flake without inputs, so without network.
check 'yard install installs user even if project fails' '
  mkdir -p ~/.config/yard
  echo "not a flake" > ~/work/test/flake.nix
  cat > ~/.config/yard/flake.nix <<END
{
  outputs = _: {
    packages.$(uname -m)-linux.user = derivation {
      name = "yard-user";
      system = "$(uname -m)-linux";
      builder = "/bin/sh";
      args = [ "-c" "echo user > \$out" ];
    };
  };
}
END
  if output=$(yard install 2>&1); then echo "succeeded: $output"; exit 1; fi
  echo "$output"
  grep -q "Failed to install project:" <<< "$output"
  [ "$(cat /yard/packages/user)" = user ]'

# From local repositories, the project's still with the broken flake.
check 'yard setup clones both, and then has nothing to do' '
  git config --global user.name test
  git config --global user.email test@localhost
  # ~/work/new as a start makes it.
  mkdir -p /tmp/dotfiles/.config /tmp/project ~/work/new
  mv ~/.config/yard /tmp/dotfiles/.config/
  mv ~/work/test/flake.nix /tmp/project/
  for repo in /tmp/dotfiles /tmp/project; do
    git -C $repo init -q --initial-branch main
    git -C $repo add --all
    git -C $repo commit -q -m test
  done
  export YARD_PROJECT_NAME=new YARD_PROJECT_REPO=/tmp/project YARD_DOTFILES_REPO=/tmp/dotfiles
  if yard setup; then echo "succeeded with a broken project flake"; exit 1; fi
  [ -e ~/work/new/flake.nix ]
  [ "$(cat /nix/var/nix/profiles/yard/new/user/user)" = user ]
  output=$(yard setup)
  echo "$output"
  grep -q "Nothing to clone" <<< "$output"'

exit "$failed"
