# Repainting requires Nushell 0.115+, with reliable startup repaint in 0.117+.
use ./prompt-git.nu git-prompt-info

def prompt-display [directory: string, text: string] {
  let home = $nu.home-dir
  let display_directory = if $directory == $home {
    "~"
  } else if ($directory | str starts-with $"($home)(char path_sep)") {
    $directory | str replace $home "~"
  } else {
    $directory
  }
  let git_segment = if ($text | is-empty) { "" } else { $" ($text)" }
  $"(ansi cyan_bold)($display_directory)(ansi reset)($git_segment) "
}

export def spawn-prompt-git-job [directory: string, generation: string] {
  job spawn --description "prompt Git status" {
    let text = (git-prompt-info $directory)
    { cwd: $directory generation: $generation text: $text } | job send --tag 748201 0
    commandline set-prompt (prompt-display $directory $text)
  }
}
