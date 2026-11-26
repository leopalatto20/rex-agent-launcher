# rex-agent-launcher

A Rex plugin that starts a coding agent in a new tab, either in your current checkout or in a fresh git worktree that cleans itself up when the agent exits.

It adds one palette action, **Agent: New Session…**, which asks two questions:

1. **Which agent?** Claude Code, Kiro or OpenCode.
2. **Where?** The current checkout, or a new worktree branched from a freshly fetched `origin/<default>` (or local `HEAD` when the repo has no `origin`).

Outside a git repo the second question is skipped and the agent starts in the pane's folder.

## Requirements

- Rex with Lua plugin support
- `git`
- [Worktrunk](https://github.com/max-sixty/worktrunk) (`wt`) for worktree mode
- At least one of the supported agents on your `PATH`:
  - [Claude Code](https://docs.anthropic.com/en/docs/claude-code) (`claude`)
  - [Kiro CLI](https://kiro.dev) (`kiro-cli`)
  - [OpenCode](https://opencode.ai) (`opencode`)

## Install

Clone the repo anywhere:

```sh
git clone https://github.com/leopalatto20/rex-agent-launcher.git ~/code/tools/rex-agent-launcher
```

Load it from `~/.config/rex/init.lua`:

```lua
dofile(os.getenv("HOME") .. "/code/tools/rex-agent-launcher/init.lua").setup({ key = "ctrl+cmd+n" })
```

`key` is optional. Without it, run the action from the palette or with `rex do agent_new`. Check the config with `rex config check`.

### Kiro setup

Kiro has no flag for extra instructions, so the launcher starts it with a dedicated agent profile named `rex-launcher`:

1. Copy Kiro's default agent to `~/.kiro/agents/rex-launcher.json` and set `"name": "rex-launcher"`.
2. Add the autonomy note to its `resources`:

   ```json
   "file:///absolute/path/to/rex-agent-launcher/instructions/autonomy.md"
   ```

3. For worktree mode, link the branch-rename note into Kiro's steering folder:

   ```sh
   ln -s /absolute/path/to/rex-agent-launcher/instructions/worktree-branch.md ~/.kiro/steering/agent-launcher-branch.md
   ```

   The note only applies on `agent/<timestamp>` branches, so it doesn't affect other Kiro sessions.

Claude Code and OpenCode need no extra setup.

## How it works

### Instructions for the agent

Every launched agent is told that it runs in a background tab, that you get notified when it stops, and that it should stop with one clear question or decision. The text lives in [`instructions/autonomy.md`](instructions/autonomy.md) and is passed:

- to Claude Code with `--append-system-prompt`
- to Kiro through the `rex-launcher` profile's `resources`
- to OpenCode through `OPENCODE_CONFIG_CONTENT`, merged with your global config. OpenCode runs with `--standalone` so each tab gets its own server and honors the per-launch config.

### Worktree mode

- The worktree starts on a temporary branch `agent/<yyyymmdd>-<hhmmss>`. The agent is told to rename it to a descriptive name before its first commit ([`instructions/worktree-branch.md`](instructions/worktree-branch.md)).
- Worktrunk creates the worktree, so its `worktree-path` template and hooks apply. Hook output and errors show up in the tab.
- If the fetch fails or the branch already exists, the tab shows the error and nothing is created.
- When the agent exits, or the tab is closed, the worktree is removed with `wt remove` (no force). A worktree with uncommitted changes is kept, and the tab tells you where it is. The branch is deleted only if it was merged.

Resuming a finished worktree session later is not supported, since its folder is gone.

## Adding an agent

Agents are a plain list at the top of [`init.lua`](init.lua):

```lua
{ id = "claude", title = "Claude Code", argv = { "claude" }, instruct = "--append-system-prompt" },
```

- `argv` is the command to run.
- `instruct` is a flag that takes the instruction text as its next argument.
- `instruct_env` is an environment variable that takes an OpenCode-style JSON config with an `instructions` list of file paths.

An agent with neither gets no instructions from the launcher.

## Contributing

Issues and pull requests are welcome. Please keep changes small and focused, and test them by running `rex do agent_new` in a git repo, a repo without `origin`, and a non-git folder.

## License

[MIT](LICENSE)
