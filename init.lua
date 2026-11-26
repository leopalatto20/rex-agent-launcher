local M = {}

local SHELL = "com.superlogical.terminal.shell"
local TERMINAL = "com.superlogical.terminal"

local AGENTS = {
  { id = "claude", title = "Claude Code", argv = { "claude" } },
  { id = "kiro", title = "Kiro", argv = { "kiro-cli", "chat" } },
}

local WORKTREE_SCRIPT = [[
set -e
default=$1
branch=$2
program=$3
shift 3
if git show-ref --verify --quiet "refs/heads/$branch"; then
  echo "Branch $branch already exists. Pick another name."
  exit 1
fi
if [ -n "$default" ]; then
  git fetch origin "$default"
  base="origin/$default"
else
  base=@
fi
set +e
cleanup() {
  git worktree list --porcelain | grep -Fqx "branch refs/heads/$branch" || return 0
  wt remove --foreground --yes "$branch"
}
trap 'trap - HUP TERM; cleanup >/dev/null 2>&1; exit 129' HUP TERM
wt switch --create "$branch" --base "$base" --no-cd -x "$program" -- "$@"
trap - HUP TERM
if ! cleanup; then
  printf '\nThe worktree for %s was kept. Press enter to close.' "$branch"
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

local function input(spec)
  local answer, reason = rex.ui.input(spec)
  if answer == nil then
    if reason == "busy" then fail("Rex is already asking something else. Answer or close that, then try again.") end
    return nil
  end
  if type(answer) == "table" then answer = answer.text end
  return trim(answer)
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

local function new_session(ctx)
  local dir = pane_cwd(ctx)
  if dir == nil then fail("couldn't tell which folder this pane is in.") end

  local agent = choose_agent()
  if agent == nil then return end

  local root = git(dir, "rev-parse", "--show-toplevel")
  if root == nil then
    open_tab(ctx, agent.title .. ": " .. dir:match("([^/]+)/*$"), dir, agent.argv)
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
    open_tab(ctx, agent.title .. ": " .. repo, root, agent.argv)
    return
  end

  local branch = input{
    title = "Branch for the new worktree",
    placeholder = "Branch name",
    value = "agent/" .. os.date("%Y%m%d-%H%M"),
  }
  if branch == nil or branch == "" then return end

  local command = { "sh", "-c", WORKTREE_SCRIPT, "agent-launcher", base, branch }
  for _, part in ipairs(agent.argv) do command[#command + 1] = part end
  open_tab(ctx, agent.title .. ": " .. branch, root, command)
end

function M.setup(opts)
  opts = opts or {}

  rex.action{
    name = "agent_new",
    title = "Agent: New Session…",
    description = "Start Claude Code or Kiro in a new tab, in this checkout or a new worktree.",
    category = "Agent",
    keywords = "agent claude kiro worktree session launch new",
    run = function(ctx) new_session(ctx) end,
  }

  if opts.key ~= nil then rex.bind(opts.key, "agent_new") end
end

return M
