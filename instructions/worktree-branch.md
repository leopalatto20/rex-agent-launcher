# Temporary worktree branches

If the current git branch matches `agent/<yyyymmdd>-<hhmmss>` (for example `agent/20261126-161205`), the Rex agent launcher created it as a placeholder for a fresh worktree.
Once you understand the user's task, and before your first commit, rename the branch to a short descriptive kebab-case name with `git branch -m <name>`. Rename it only once.
On any other branch, ignore this note.
