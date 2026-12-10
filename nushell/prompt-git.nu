# Query Git once per refresh. Git output is never written to the terminal on error.
export def git-prompt-info [directory: string] {
  let result = (try {
    with-env { GIT_OPTIONAL_LOCKS: "0" } {
      ^git --no-optional-locks -c status.showStash=false -C $directory status --porcelain=v1 --branch --ahead-behind --untracked-files=normal --ignore-submodules=dirty | complete
    }
  } catch {
    { exit_code: 1 stdout: "" }
  })

  if $result.exit_code != 0 { return "" }

  let lines = ($result.stdout | lines)
  let heading = ($lines | first | default "")
  if not ($heading | str starts-with "## ") { return "" }

  let raw_branch = ($heading | str substring 3.. | split row "..." | first)
  let branch = if ($raw_branch | str starts-with "No commits yet on ") {
    $raw_branch | str replace "No commits yet on " ""
  } else if ($raw_branch | str starts-with "Initial commit on ") {
    $raw_branch | str replace "Initial commit on " ""
  } else if ($raw_branch | str starts-with "HEAD ") {
    "detached HEAD"
  } else {
    $raw_branch
  }

  let changes = ($lines | skip 1)
  let untracked = ($changes | where {|line| $line | str starts-with "?? " } | length)
  let tracked = ($changes | where {|line| not ($line | str starts-with "?? ") } | length)
  let tracked_text = if $tracked > 0 { $" ~($tracked)" } else { "" }
  let untracked_text = if $untracked > 0 { $" ?($untracked)" } else { "" }
  let ahead = ($heading | parse --regex 'ahead (?<count>\d+)' | get -o 0.count)
  let behind = ($heading | parse --regex 'behind (?<count>\d+)' | get -o 0.count)
  let ahead_text = if $ahead != null { $" ↑($ahead)" } else { "" }
  let behind_text = if $behind != null { $" ↓($behind)" } else { "" }
  # Git cannot count unpushed commits without an upstream to compare against.
  let upstream_text = if $raw_branch == "HEAD" or ($raw_branch | str starts-with "HEAD ") {
    ""
  } else if ($heading | str ends-with " [gone]") {
    " [upstream gone]"
  } else if not ($heading | str contains "...") {
    " [no upstream]"
  } else {
    ""
  }
  $"(ansi purple)on  ($branch)(ansi reset)(ansi green)($ahead_text)(ansi yellow)($behind_text)($upstream_text)(ansi red)($tracked_text)($untracked_text)(ansi reset)"
}
