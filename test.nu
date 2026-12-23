#!/usr/bin/env nu
# Checks an image from inside, in a container without volumes: `build test`
# runs it. It deletes from /nix and writes to the home directory: never run it
# in a yard you use.

use std/assert

const self = path self
const roots = '/nix/var/nix/profiles/yard'

# A user flake without inputs, so without network.
const user_flake = r#'{
  outputs = _: let
    package = system: {
      user = derivation {
        name = "yard-user";
        inherit system;
        builder = "/bin/sh";
        args = [ "-c" "echo user > $out" ];
      };
    };
  in {
    packages.aarch64-linux = package "aarch64-linux";
    packages.x86_64-linux = package "x86_64-linux";
  };
}'#

# Run every check, in order: later ones use what earlier ones made. Each is a
# process of its own, whose output is shown only if it fails.
def main [] {
  if $env.YARD_PROJECT_NAME != 'test' {
    error make --unspanned {msg: 'Not in a test container: use `./build test`.'}
  }
  let failed = [start syntax ssh list mark clean-dry-run clean install setup] | where {|name|
    let result = ^$nu.current-exe $self $name | complete
    if $result.exit_code == 0 {
      print $'ok      ($name)'
    } else {
      print $'FAILED  ($name)' $result.stdout $result.stderr
    }
    $result.exit_code != 0
  }
  if ($failed | is-not-empty) { exit 1 }
}

# The container starts its SSH server.
def "main start" [] {
  for _ in 1..60 {
    if (ssh-keyscan -p 2222 localhost | complete | get stdout | is-not-empty) { return }
    sleep 500ms
  }
  error make --unspanned {msg: 'No SSH server on port 2222 after 30 seconds'}
}

# The scripts parse.
def "main syntax" [] {
  [
    ...(glob /yard/bin/yard*)
    /usr/share/nushell/vendor/autoload/yard-shell.nu
  ]
  | each {|script| assert (nu-check --debug $script) $script }
  bash -n /yard/direnv/direnvrc
}

# An SSH login works, with the yard's environment.
def "main ssh" [] {
  mkdir ~/share/ssh
  let key = '~/share/ssh/id_ed25519' | path expand
  ssh-keygen -q -t ed25519 -N '' -f $key
  let output = (
    ssh -p 2222 -i $key -o BatchMode=yes -o StrictHostKeyChecking=no dev@localhost
      'yard status; print ($env.PATH | str join " ") $env.YARD_PROJECT_NAME'
  )
  print $output
  assert str contains $output 'Projects in /nix:'
  assert str contains $output '/yard/packages/project/bin'
  assert equal ($output | lines | last) 'test'
}

# yard list names the image's packages.
def "main list" [] {
  assert ('nushell' in (nu -c 'yard list image | to text'))
}

# The start marks the project as used, and keeps marking it. It adds the
# image's root, in place of another release's, and yard status reads it.
def "main mark" [] {
  let dir = $roots | path join 'test'
  assert ((ls --directory $dir | get 0.modified) > (date now) - 5min)

  let release = open --raw /etc/os-release | from dotenv | get VERSION_ID
  let target = link-target /yard/packages/image
  let image_dir = $dir | path join 'image'
  let root = {name: ($image_dir | path join $release), target: $target}
  assert equal (ls --long $image_dir | select name target) [$root]
  ln -s $target ($image_dir | path join '0.0.1')
  nu -c 'source /yard/bin/yard-start; add-image-root'
  assert equal (ls --long $image_dir | select name target) [$root]

  let project = nu -c 'source /yard/bin/yard; projects | to json' | from json | where project == 'test' | first
  assert equal $project.release $release
  assert equal $project.image ($target | path basename | str substring 0..31)

  let processes = ps --long | get command
  print $processes
  assert ($processes | any {|command| $command =~ 'sh -c while sleep 1h' })
}

# yard clean --dry-run shows what's unused, and deletes nothing. Makes what
# the next check deletes: projects old and recent, by the time of their
# directory, and two workspaces of this one, one of them gone.
def "main clean-dry-run" [] {
  cd $roots
  mkdir ~/work/test/a+b old/user old/workspaces/other recent/user recent/workspaces/other
  touch ~/work/test/a+b/.envrc
  mkdir 'test/workspaces/test+a%2Bb' test/workspaces/test+gone
  touch --date '40 days ago' old test recent/workspaces/other
  'unused' | save /tmp/unused
  let unused = nix-store --add /tmp/unused

  let before = glob **/*
  let output = yard clean --dry-run
  print $output
  assert equal (glob **/*) $before
  assert ($unused | path exists)
  assert equal ($output | lines | where $it starts-with 'Would delete' | length) 2
}

# yard clean deletes unused projects, and this one's workspaces that are gone.
def "main clean" [] {
  yard clean --old-generations
  cd $roots
  assert equal (ls | get name | sort) [recent test]
  assert equal (ls recent/workspaces | get name) [recent/workspaces/other]
  assert equal (ls test/workspaces | get name) ['test/workspaces/test+a%2Bb']
}

# yard install installs user even if project fails, and reports it.
def "main install" [] {
  mkdir ~/.config/yard
  'not a flake' | save ~/work/test/flake.nix
  $user_flake | save ~/.config/yard/flake.nix
  let result = yard install | complete
  print $result
  assert not equal $result.exit_code 0
  assert str contains $result.stderr 'Failed to install project:'
  assert equal (open --raw /yard/packages/user | str trim) 'user'
}

# yard setup clones the dotfiles and the project, installs user though the
# project's flake is broken, and has nothing to do the next time.
def "main setup" [] {
  # ~/work/new as a start makes it.
  mkdir /tmp/dotfiles/.config /tmp/project ~/work/new
  mv ~/.config/yard /tmp/dotfiles/.config/
  mv ~/work/test/flake.nix /tmp/project/
  for repo in [/tmp/dotfiles /tmp/project] {
    git -C $repo init --quiet --initial-branch main
    git -C $repo add --all
    git -C $repo -c user.name=test -c user.email=test@localhost commit --quiet -m test
  }
  $env.YARD_PROJECT_NAME = 'new'
  $env.YARD_PROJECT_REPO = '/tmp/project'
  $env.YARD_DOTFILES_REPO = '/tmp/dotfiles'

  let first = yard setup | complete
  print $first
  assert not equal $first.exit_code 0
  assert ('~/work/new/flake.nix' | path expand | path exists)
  assert equal (open --raw ($roots | path join 'new/user/user') | str trim) 'user'

  let second = yard setup | complete
  print $second
  assert equal $second.exit_code 0
  assert str contains $second.stdout 'Nothing to clone'
}

def link-target [link: string]: nothing -> string {
  ls --long --directory $link | get 0.target
}
