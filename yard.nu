# The container's environment for Nu sessions, from /etc/environment, which
# `yard entrypoint` writes at every start, as it passes it to SSH sessions
# with sshd's SetEnv. For sessions that get neither, such as one with a
# cleared environment.
#
# A vendor autoload file: Nu loads it at startup, after the user's config. So
# it only adds: the variables that aren't set, and the PATH entries that are
# missing, in front, keeping the order of those that are there.

if ('/etc/environment' | path exists) {
  let yard_env = open --raw /etc/environment | from dotenv
  load-env (
    $yard_env
    | reject --optional PATH
    | transpose name value
    | where name not-in ($env | columns)
    | reduce --fold {} {|it, acc| $acc | insert $it.name $it.value }
  )
  let path = $env.PATH | split row (char esep)
  $env.PATH = $yard_env.PATH? | default '' | split row (char esep)
  | where $it != '' and $it not-in $path
  | append $path
}
