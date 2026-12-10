use std/assert
source ../nushell/prompt.nu

const REPO_ROOT = (path self | path dirname | path dirname)
cd $REPO_ROOT
let repo = $env.PWD
let outside = $nu.home-dir
assert ($repo != $outside) "Run this test from the repository root"

# Exercise actual Git status against an isolated repository, including untracked
# files, staged/unstaged changes, detached HEAD, and a non-repository directory.
let temp = (mktemp -d)
try {
  ^git -C $temp init --quiet --initial-branch=prompt-test
  if $env.LAST_EXIT_CODE != 0 { error make { msg: "git init failed" } }
  assert ((prompt-git-info $temp | ansi strip) | str contains 'on  prompt-test')
  "original" | save ($temp | path join "tracked.txt")
  ^git -C $temp add tracked.txt
  ^git -C $temp -c user.name=PromptTest -c user.email=prompt@example.invalid commit --quiet -m initial
  if $env.LAST_EXIT_CODE != 0 { error make { msg: "git commit failed" } }
  "modified" | save --force ($temp | path join "tracked.txt")
  "untracked" | save ($temp | path join "untracked.txt")
  let actual = (prompt-git-info $temp | ansi strip)
  assert ($actual | str contains 'on  prompt-test')
  assert ($actual | str contains '~1')
  assert ($actual | str contains '?1')
  assert ($actual | str contains '[no upstream]')
  assert (not ($actual | str contains '↑'))
  assert (not ($actual | str contains '↓'))

  # Use a local remote-tracking ref: no network or user Git settings required.
  ^git -C $temp remote add origin $temp
  ^git -C $temp update-ref refs/remotes/origin/prompt-test HEAD
  ^git -C $temp config branch.prompt-test.remote origin
  ^git -C $temp config branch.prompt-test.merge refs/heads/prompt-test
  ^git -C $temp add tracked.txt
  ^git -C $temp -c user.name=PromptTest -c user.email=prompt@example.invalid commit --quiet -m second
  if $env.LAST_EXIT_CODE != 0 { error make { msg: "ahead commit failed" } }
  let ahead = (prompt-git-info $temp | ansi strip)
  assert ($ahead | str contains '↑1')
  assert (not ($ahead | str contains '↓'))
  assert (not ($ahead | str contains '[no upstream]'))

  # An amended, already-pushed commit diverges from the upstream commit.
  ^git -C $temp update-ref refs/remotes/origin/prompt-test HEAD
  ^git -C $temp -c user.name=PromptTest -c user.email=prompt@example.invalid commit --quiet --amend -m amended
  if $env.LAST_EXIT_CODE != 0 { error make { msg: "amend failed" } }
  let diverged = (prompt-git-info $temp | ansi strip)
  assert ($diverged | str contains '↑1')
  assert ($diverged | str contains '↓1')

  ^git -C $temp reset --quiet --hard HEAD~1
  let behind = (prompt-git-info $temp | ansi strip)
  assert (not ($behind | str contains '↑'))
  assert ($behind | str contains '↓1')

  ^git -C $temp update-ref -d refs/remotes/origin/prompt-test
  assert ((prompt-git-info $temp | ansi strip) | str contains '[upstream gone]')

  ^git -C $temp checkout --quiet --detach
  let detached = (prompt-git-info $temp | ansi strip)
  assert ($detached | str contains 'detached HEAD')
  assert (not ($detached | str contains '[no upstream]'))
} finally {
  rm --recursive --force $temp
}
assert equal (prompt-git-info $outside) ""

# Fill the active-job slot with a deliberately slow worker, then check prompt
# refresh stays fast and refuses a late result from an earlier directory visit.
let old_generation = "old-visit"
let initial_job = (job spawn {
  sleep 1200ms
  { cwd: $repo generation: $old_generation text: "stale branch" } | job send --tag $PROMPT_GIT_TAG 0
})
$env.NU_PROMPT_GIT = { cwd: $repo text: "" job: $initial_job generation: $old_generation }

let elapsed = (timeit { prompt-git-refresh })
assert ($elapsed < 500ms) "Starting slow Git must not block prompt rendering"
assert equal $env.NU_PROMPT_GIT.text ""

# A fast return to the same directory must not resurrect an earlier result.
cd $outside
prompt-git-refresh
cd $repo
prompt-git-refresh
assert ($env.NU_PROMPT_GIT.job != $initial_job)
assert ($initial_job not-in (job list | get id))
sleep 1500ms
prompt-git-refresh
assert (not (($env.NU_PROMPT_GIT.text | ansi strip) | str contains 'stale branch'))

sleep 1500ms
prompt-git-refresh
let text = ($env.NU_PROMPT_GIT.text | ansi strip)
assert ($text | str contains 'on ')

cd $outside
prompt-git-refresh
assert equal $env.NU_PROMPT_GIT.text ""
assert (not ((do $env.PROMPT_COMMAND | ansi strip) | str contains 'on '))

# Starting a command cancels a previous worker before it can repaint a later prompt.
let slow = (job spawn { sleep 5sec })
$env.NU_PROMPT_GIT = ($env.NU_PROMPT_GIT | upsert job $slow)
prompt-git-cancel
assert ($slow not-in (job list | get id))
assert equal $env.NU_PROMPT_GIT.job null

$env.LAST_EXIT_CODE = 1
assert ((do $env.PROMPT_INDICATOR) | str contains (ansi red))
$env.LAST_EXIT_CODE = 0
assert ((do $env.PROMPT_INDICATOR) | str contains (ansi green))
$env.CMD_DURATION_MS = "1200"
assert ((do $env.PROMPT_COMMAND_RIGHT | ansi strip) | str contains "1.20 sec")

print "Prompt tests passed."
