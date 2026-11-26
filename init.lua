local M = {}

local SHELL = "com.superlogical.terminal.shell"
local TERMINAL = "com.superlogical.terminal"
local DIR = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/[^/]*$")

local AGENTS = {
  { id = "claude", title = "Claude Code", argv = { "claude" }, instruct = "--append-system-prompt" },
  { id = "kiro", title = "Kiro", argv = { "kiro-cli", "chat", "--trust-workspace", "--agent", "rex-launcher" } },
  { id = "opencode", title = "OpenCode", argv = { "opencode", "--standalone" }, instruct_env = "OPENCODE_CONFIG_CONTENT" },
}

local RENAME_HINT = "You are working in a fresh git worktree on the temporary branch %s."
  .. " Once you understand the user's task, and before your first commit, rename the branch"
  .. " to a short descriptive kebab-case name with `git branch -m <name>`. Rename it only once."

local WORKTREE_SCRIPT = [[
set -e
default=$1
branch=$2
shift 2
if git show-ref --verify --quiet "refs/heads/$branch"; then
  echo "Branch $branch already exists."
  exit 1
fi
if [ -n "$default" ]; then
  git fetch origin "$default"
  base="origin/$default"
else
  base=@
fi
wt switch --create "$branch" --base "$base" --no-cd
path=$(git worktree list --porcelain | awk -v ref="branch refs/heads/$branch" '/^worktree /{p=substr($0,10)} $0==ref{print p}')
if [ -z "$path" ]; then
  echo "No worktree was created for $branch."
  exit 1
fi
set +e
cleanup() {
  [ -d "$path" ] || return 0
  wt remove --foreground --yes "$path"
}
trap 'trap - HUP TERM; cleanup >/dev/null 2>&1; exit 129' HUP TERM
(cd "$path" && exec "$@")
trap - HUP TERM
if ! cleanup; then
  printf '\nThe worktree at %s was kept. Press enter to close.' "$path"
  read -r _
fi
]]

local function fail(message)
  error("agent launcher: " .. message, 0)
end

local function trim(text)
  return (tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function file_path(url)
  if type(url) ~= "string" then return nil end
  local path = url:match("^file://[^/]*(/.*)$")
  if path == nil then return nil end
  return (path:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end))
end

local function pane_cwd(ctx)
  if ctx.block_id == nil then return nil end
  local info = rex.block.call(TERMINAL, "process", { block_id = ctx.block_id })
  if type(info) == "table" and type(info.foreground) == "table"
    and type(info.foreground.cwd) == "string" and info.foreground.cwd ~= "" then
    return info.foreground.cwd
  end
  local pwd = rex.block.call(TERMINAL, "pwd", { block_id = ctx.block_id })
  if type(pwd) ~= "table" then return nil end
  return file_path(pwd.pwd)
end

local function git(dir, ...)
  local result = rex.exec({ "git", ... }, { cwd = dir, timeout = 10 })
  if result == nil or not result.ok then return nil end
  return trim(result.stdout)
end

local function pick(spec)
  local answer, reason = rex.ui.pick(spec)
  if answer == nil then
    if reason == "busy" then fail("Rex is already asking something else. Answer or close that, then try again.") end
    return nil
  end
  return answer
end

local function choose_agent()
  local items = {}
  for _, agent in ipairs(AGENTS) do
    items[#items + 1] = { id = agent.id, title = agent.title, subtitle = table.concat(agent.argv, " ") }
  end
  local id = pick{ title = "New agent session", placeholder = "Agent", items = items }
  for _, agent in ipairs(AGENTS) do
    if agent.id == id then return agent end
  end
  return nil
end

local function default_branch(root)
  if git(root, "remote", "get-url", "origin") == nil then return "" end
  local head = git(root, "symbolic-ref", "--short", "refs/remotes/origin/HEAD")
  if head ~= nil and head:sub(1, 7) == "origin/" then return head:sub(8) end
  return "main"
end

local function open_tab(ctx, label, dir, command)
  local _, err = rex.session.new_window{
    session_id = ctx.session_id,
    window_label = label,
    focus = true,
    layout = { block = { flavor = SHELL, label = label, options = { command = command, cwd = dir } } },
  }
  if err ~= nil then fail("couldn't open a tab: " .. tostring(err)) end
end

local function json_string(text)
  return '"' .. text:gsub('[\\"]', '\\%0') .. '"'
end

local function instruction_text(name)
  local path = DIR .. "/instructions/" .. name
  local file, err = io.open(path, "r")
  if file == nil then fail("couldn't read " .. path .. ": " .. tostring(err)) end
  local text = file:read("*a")
  file:close()
  return trim((text:gsub("^#[^\n]*\n", "")))
end

local function agent_command(agent, hint)
  local command = {}
  if agent.instruct_env ~= nil then
    local files = { json_string(DIR .. "/instructions/autonomy.md") }
    if hint then files[#files + 1] = json_string(DIR .. "/instructions/worktree-branch.md") end
    command = { "env", agent.instruct_env .. '={"instructions":[' .. table.concat(files, ",") .. "]}" }
  end
  for _, part in ipairs(agent.argv) do command[#command + 1] = part end
  if agent.instruct ~= nil then
    command[#command + 1] = agent.instruct
    local autonomy = instruction_text("autonomy.md")
    command[#command + 1] = hint and (autonomy .. " " .. hint) or autonomy
  end
  return command
end

local function new_session(ctx)
  local dir = pane_cwd(ctx)
  if dir == nil then fail("couldn't tell which folder this pane is in.") end

  local agent = choose_agent()
  if agent == nil then return end

  local root = git(dir, "rev-parse", "--show-toplevel")
  if root == nil then
    open_tab(ctx, agent.title .. ": " .. dir:match("([^/]+)/*$"), dir, agent_command(agent))
    return
  end
  local repo = root:match("([^/]+)/*$")
  local base = default_branch(root)

  local where = pick{
    title = agent.title .. " in " .. repo,
    placeholder = "Where should it work?",
    items = {
      { id = "checkout", title = "Current checkout", subtitle = root },
      { id = "worktree", title = "New worktree", subtitle = base == "" and "From local HEAD, removed when the agent exits"
        or "From a fresh origin/" .. base .. ", removed when the agent exits" },
    },
  }
  if where == nil then return end

  if where == "checkout" then
    open_tab(ctx, agent.title .. ": " .. repo, root, agent_command(agent))
    return
  end

  local branch = "agent/" .. os.date("%Y%m%d-%H%M%S")
  local command = { "sh", "-c", WORKTREE_SCRIPT, "agent-launcher", base, branch }
  for _, part in ipairs(agent_command(agent, string.format(RENAME_HINT, branch))) do
    command[#command + 1] = part
  end
  open_tab(ctx, agent.title .. ": " .. repo .. " worktree", root, command)
end

function M.setup(opts)
  opts = opts or {}

  rex.action{
    name = "agent_new",
    title = "Agent: New Session…",
    description = "Start Claude Code, Kiro or OpenCode in a new tab, in this checkout or a new worktree.",
    category = "Agent",
    keywords = "agent claude kiro opencode worktree session launch new",
    run = function(ctx) new_session(ctx) end,
  }

  if opts.key ~= nil then rex.bind(opts.key, "agent_new") end
end

return M
