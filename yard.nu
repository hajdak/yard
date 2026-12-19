# The container's environment, from /etc/environment, which `yard entrypoint`
# writes at every start, for interactive Nu sessions that don't inherit it.
# SSH sessions get it with sshd's SetEnv and `podman exec` ones from the
# container, but not, say, one started with a cleared environment.
#
# A vendor autoload file: Nu loads it only in interactive sessions (not for
# `nu -c` or scripts), after the user's config. So it only adds: the variables
# that aren't set, and the PATH entries that are missing, in front, keeping
# the order of those that are there.
do --env {
  let yard_env = open --raw /etc/environment | from dotenv
  load-env ($yard_env | reject --optional ...($env | columns))
  let path = $env.PATH | split row (char esep)
  $env.PATH = $yard_env.PATH? | default '' | split row (char esep) | compact --empty
  | where $it not-in $path
  | append $path
}
