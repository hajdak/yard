# What the yard scripts share, yard-image, yard-start and yard: paths, and the
# names in them. Only that: a change here reruns `yard-image provision` when
# the image is built.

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
# which is in /yard/bin: a link to its store path. Its hash is the image's
# version.
export const image_link = $packages_dir | path join 'image'

# Everything yard keeps in /nix, which every project's yard shares, in one
# place to look at: deleting something here lets the next collection delete
# what only it kept. Under Nix's profiles directory, where Nix finds roots at
# any depth, and nix-collect-garbage old generations.
export const roots_dir = '/nix/var/nix/profiles/yard'

# A root for each image version: links to the image package's store path. The
# entrypoint copies the package into /nix (see Containerfile), and `yard-start
# entrypoint` adds its root.
export const image_roots_dir = $roots_dir | path join 'images'

# A directory for each project: its profiles, project and user, with their
# generations, and in workspaces/ the cache and GC roots of the environment
# of each workspace, a directory in ~/work with an .envrc (see
# direnv/direnvrc).
export const project_roots_dir = $roots_dir | path join 'projects'

# The release of this yard's image, such as 1.2.3, or dev for a local build.
export def image-release []: nothing -> string {
  open --raw /etc/os-release | from dotenv | get VERSION_ID
}

# This image's root: its release, to read, and its version, which tells apart
# local builds, all dev.
export def image-root-name []: nothing -> string {
  $'(image-release)-(image-version)'
}

export def image-version []: nothing -> string {
  image-store-path | path basename | str substring 0..31
}

export def image-store-path []: nothing -> string {
  ls --long --directory $image_link | get 0.target
}

export def project-dir []: nothing -> string {
  $work_dir | path join $env.YARD_PROJECT_NAME
}

export def project-roots-dir []: nothing -> string {
  $project_roots_dir | path join $env.YARD_PROJECT_NAME
}

export def profile-dir [name: string]: nothing -> string {
  project-roots-dir | path join $name
}
