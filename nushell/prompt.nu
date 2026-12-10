# Native prompt. Git runs in a background job and repaints the prompt when it
# finishes on Nushell 0.117+.
const PROMPT_GIT_TAG = 748201
const PROMPT_DIR = (path self | path dirname)

def prompt-git-info [directory: string] {
  use ($PROMPT_DIR | path join "prompt-git.nu") git-prompt-info
  git-prompt-info $directory
}

def prompt-render [directory: string, git_info: string] {
  let home = $nu.home-dir
  let display_directory = if $directory == $home {
    "~"
  } else if ($directory | str starts-with $"($home)(char path_sep)") {
    $directory | str replace $home "~"
  } else {
    $directory
  }
  let git_segment = if ($git_info | is-empty) { "" } else { $" ($git_info)" }
  $"(ansi cyan_bold)($display_directory)(ansi reset)($git_segment) "
}

def --env prompt-git-cancel [] {
  let job = ($env.NU_PROMPT_GIT?.job? | default null)
  if $job != null and $job in (job list | get id) {
    try { job kill $job }
  }
  if "NU_PROMPT_GIT" in $env {
    $env.NU_PROMPT_GIT = ($env.NU_PROMPT_GIT | upsert job null)
  }
}

def --env prompt-git-refresh [] {
  let directory = $env.PWD
  mut state = ($env.NU_PROMPT_GIT? | default { cwd: $directory text: "" job: null generation: (random chars -l 16) })

  if $state.cwd != $directory {
    $state = ($state | upsert cwd $directory | upsert text "" | upsert generation (random chars -l 16))
  }

  # A private mailbox tag avoids consuming messages from other background jobs.
  loop {
    let message = (try { job recv --tag $PROMPT_GIT_TAG --timeout 0sec } catch { null })
    if $message == null { break }
    if $message.cwd == $directory and $message.generation == $state.generation {
      $state = ($state | upsert text $message.text)
    }
  }

  # A previous query may still be running for an earlier prompt or directory.
  # Cancel it before starting a replacement so it cannot repaint stale data.
  if $state.job != null and $state.job in (job list | get id) {
    try { job kill $state.job }
  }
  # Discard results that finished between the first mailbox read and cancel.
  loop {
    let message = (try { job recv --tag $PROMPT_GIT_TAG --timeout 0sec } catch { null })
    if $message == null { break }
    if $message.cwd == $directory and $message.generation == $state.generation {
      $state = ($state | upsert text $message.text)
    }
  }
  let generation = (random chars -l 16)
  use ($PROMPT_DIR | path join "prompt-repaint.nu") spawn-prompt-git-job
  let job = (spawn-prompt-git-job $directory $generation)
  $state = ($state | upsert job $job | upsert generation $generation)

  $env.NU_PROMPT_GIT = $state
}

$env.config.hooks.pre_prompt = ($env.config.hooks.pre_prompt | default [] | append {|| prompt-git-refresh })
$env.config.hooks.pre_execution = ($env.config.hooks.pre_execution | default [] | append {|| prompt-git-cancel })

$env.PROMPT_COMMAND = {||
  let git_info = ($env.NU_PROMPT_GIT?.text? | default "")
  prompt-render $env.PWD $git_info
}

$env.PROMPT_INDICATOR = {||
  let color = if ($env.LAST_EXIT_CODE? | default 0) == 0 { ansi green } else { ansi red }
  $"($color)❯(ansi reset) "
}
$env.PROMPT_MULTILINE_INDICATOR = "::: "
$env.PROMPT_COMMAND_RIGHT = {||
  let duration = ($env.CMD_DURATION_MS? | default "0823")
  let milliseconds = (try { $duration | into int } catch { 0 })
  if $duration != "0823" and $milliseconds >= 500 {
    $"(ansi dark_gray)(($milliseconds * 1ms) | format duration sec)(ansi reset)"
  } else {
    ""
  }
}
