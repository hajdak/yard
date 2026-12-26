# Yard's setup of interactive Nu sessions: the container's environment, each
# workspace's from its project flake's dev shell, the welcome, and yard's commands.
#
# A vendor autoload file: Nu loads it only in interactive sessions (not for
# `nu -c` or scripts), after the user's config.

# The container's environment, from /etc/environment, which `yard-start
# entrypoint` writes at every start, for sessions that don't inherit it. SSH
# sessions get it with sshd's SetEnv and `podman exec` ones from the container,
# but not, say, one started with a cleared environment. As it's loaded after the
# user's config, it only adds: the variables that aren't set, and the PATH
# entries that are missing, in front, keeping the order of those that are
# there.
do --env {
  let yard_env = %open --raw /etc/environment | from dotenv
  load-env ($yard_env | reject --optional ...($env | columns))
  let path = $env.PATH | split row (char esep)
  $env.PATH = $yard_env.PATH? | default '' | split row (char esep) | compact --empty
  | where $it not-in $path
  | append $path
}

# Each workspace's environment, from its project flake's dev shell (`use flake`
# in its .envrc): before each prompt, direnv loads it in a directory that has
# one, and unloads it on leaving. It reports what changed as JSON: null for a
# variable to unset, and PATH as one string.
$env.config.hooks.pre_prompt = $env.config.hooks.pre_prompt? | default [] | append {||
  let changes = ^direnv export json | from json | default {}
  let unset = $changes | columns | where {|name| ($changes | get $name) == null }
  hide-env --ignore-errors ...$unset
  load-env ($changes | reject ...$unset)
  if ($env.PATH | describe) == string {
    $env.PATH = $env.PATH | split row (char esep)
  }
}

# Yard's welcome in place of Nu's full one, the default, unless the user's
# config chose another or none. In the logo's colors, the robot's orange and
# the grass's green. The robot is Nerd Fonts' md-robot: a box in other fonts.
if $env.config.show_banner in [true full] {
  $env.config.show_banner = false
  let robot = $"(ansi '#ff951a')(char --unicode f06a9)"
  let green = ansi '#74c862'
  let reset = ansi reset
  print $'($robot)($green)Yard($reset): Welcome to project ($green)($env.YARD_PROJECT_NAME)($reset). For help: yard --help'
}

# yard's commands, in the session itself, so Tab completes them and their flags,
# and they give tables. `yard` alone is still the script, which shows its help.
use /yard/bin/yard.nu
