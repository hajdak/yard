# What the yard scripts share, yard-image, yard-start and yard: paths, and the
# names in them. Only that: a change here reruns `yard-image provision` when
# the image is built.
#
# Interactive sessions load this and yard.nu after the user's config, whose
# aliases and commands would replace the ones used here. So those people often
# replace have a sigil: % for Nu's own, such as %ls, and ^ for programs.

export const home_dir = '/home/dev'
export const work_dir = $home_dir | path join 'work'

# Everything yard adds to the image, in one place to look at.
export const yard_dir = '/yard'

# Links to what a yard's tools come from: the image package, and the project's
# profiles, project and user. At the same path in every yard, so PATH doesn't
# depend on the project: the image is the same for every project, which is
# named only when its container starts. Outside /nix, which every yard shares,
# and outside home, a volume.
export const packages_dir = $yard_dir | path join 'packages'

# The image package, everything the image is made of, Nu included, but Nix,
# which is in /yard/bin: a link to its store path, which has the image's hash.
export const image_link = $packages_dir | path join 'image'

# Everything yard keeps in /nix, which every project's yard shares, in one
# place to look at: a directory for each project, whose time says when a yard
# last used it. Deleting something here lets the next collection delete what
# only it kept. Under Nix's profiles directory, where Nix finds roots at any
# depth, and nix-collect-garbage old generations.
#
# A project's directory has:
# - image/: a link to the store path of the image its yard runs, named after
#   the image's version. The entrypoint copies the image package into /nix (see
#   Containerfile), and `yard-start entrypoint` makes the link;
# - project/ and user/: its profiles, each with its generations. In
#   directories of their own, as deleting a generation sets the time of the
#   directory it's in;
# - workspaces/: the cache and GC roots of the environment of each workspace,
#   a directory in ~/work with an .envrc (see direnv/direnvrc).
export const roots_dir = '/nix/var/nix/profiles/yard'

# The version of this yard's image, such as 1.2.3, or dev for a local build.
export def image-version []: nothing -> string {
  %open --raw /etc/os-release | from dotenv | get VERSION_ID
}

export def image-hash []: nothing -> string {
  image-store-path | path basename | str substring 0..31
}

export def image-store-path []: nothing -> string {
  %ls --long --directory $image_link | get 0.target
}

export def project-dir []: nothing -> string {
  $work_dir | path join $env.YARD_PROJECT_NAME
}

export def project-roots-dir []: nothing -> string {
  $roots_dir | path join $env.YARD_PROJECT_NAME
}

# The profile itself: the link to its current generation.
export def profile-link [name: string]: nothing -> string {
  project-roots-dir | path join $name $name
}
