-- Smalti's review mode (spec F10). Started as `nvim --clean -i NONE -u review.lua` with SMALTI_REVIEW_MANIFEST
-- naming a JSON file written by the app: the repository, the base and head revisions, the changed files, the
-- interface words and the theme colors. Nothing here writes to the repository or to the user's Neovim config: the
-- only file written is the draft the manifest names, and decisions go to the app through `smalti review`.

local M = {}
_G.SmaltiReview = M

local manifest = vim.json.decode(table.concat(vim.fn.readfile(vim.env.SMALTI_REVIEW_MANIFEST), "\n"))
local S = manifest.strings
local ns = vim.api.nvim_create_namespace("smalti_review")

local state = { index = 1, comments = {} }

-- Reopening a review (⌘K «Reabrir revisión…») brings back the comments already written for it.
if vim.fn.filereadable(manifest.draft) == 1 then
  local ok, saved = pcall(vim.json.decode, table.concat(vim.fn.readfile(manifest.draft), "\n"))
  if ok and type(saved) == "table" and saved.id == manifest.id and type(saved.comments) == "table" then
    state.comments = saved.comments
  end
end

-- Options ------------------------------------------------------------------------------------------------------

vim.o.termguicolors = true
vim.o.mouse = "a"
vim.o.laststatus = 3
-- `%<` at the end: a narrow pane cuts the help line's last keys, never its first ones.
vim.o.statusline = S.help:gsub("%%", "%%%%") .. "%<"
vim.o.swapfile = false
vim.o.showmode = false
vim.o.ruler = false
vim.o.shortmess = vim.o.shortmess .. "IFW"
vim.o.diffopt = "internal,filler,vertical,algorithm:histogram,indent-heuristic"

local colors = manifest.colors
vim.api.nvim_set_hl(0, "Normal", { fg = colors.text })
vim.api.nvim_set_hl(0, "DiffAdd", { bg = colors.added })
vim.api.nvim_set_hl(0, "DiffDelete", { bg = colors.deleted, fg = colors.muted })
vim.api.nvim_set_hl(0, "DiffChange", { bg = colors.changed })
vim.api.nvim_set_hl(0, "DiffText", { bg = colors.changed, fg = colors.text, bold = true })
vim.api.nvim_set_hl(0, "StatusLine", { fg = colors.muted })
vim.api.nvim_set_hl(0, "SmaltiReviewComment", { fg = colors.accent, italic = true })
vim.api.nvim_set_hl(0, "SmaltiReviewHelp", { fg = colors.muted })
vim.api.nvim_set_hl(0, "SmaltiReviewList", { fg = colors.text })
vim.api.nvim_set_hl(0, "SmaltiReviewCurrent", { fg = colors.accent, bold = true })

-- Git (read only) ----------------------------------------------------------------------------------------------

local function show(revision, path)
  -- A submodule is a commit id, not a file: show the commit it points at.
  local entry = vim.fn.systemlist({ "git", "--no-pager", "-C", manifest.root, "ls-tree", revision, "--", path })[1]
  local commit = entry and entry:match("^160000 commit (%x+)")
  if commit then
    return { "Subproject commit " .. commit }
  end
  local lines = vim.fn.systemlist({ "git", "--no-pager", "-C", manifest.root, "show", revision .. ":" .. path })
  if vim.v.shell_error ~= 0 then
    return {}
  end
  return lines
end

-- Buffers and windows ------------------------------------------------------------------------------------------

local function scratch(lines, filetype)
  local buffer = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buffer, 0, -1, false, lines)
  vim.bo[buffer].bufhidden = "wipe"
  vim.bo[buffer].modifiable = false
  if filetype then
    vim.bo[buffer].filetype = filetype
  end
  return buffer
end

local list_buffer = vim.api.nvim_get_current_buf()
vim.bo[list_buffer].buftype = "nofile"
vim.bo[list_buffer].bufhidden = "hide"
local list_window = vim.api.nvim_get_current_win()
local base_window = vim.api.nvim_open_win(scratch({}), false, { split = "right", win = list_window })
local head_window = vim.api.nvim_open_win(scratch({}), false, { split = "right", win = base_window })
-- A quarter of the pane, between 18 and 32 columns: a narrow pane keeps room for the diff.
vim.api.nvim_win_set_width(list_window, math.max(18, math.min(32, math.floor(vim.o.columns / 4))))
vim.wo[list_window].winfixwidth = true
vim.wo[list_window].cursorline = true
vim.wo[list_window].number = false
if S.uncommitted then
  vim.wo[list_window].winbar = S.uncommitted:gsub("%%", "%%%%")
end
for _, window in ipairs({ base_window, head_window }) do
  vim.wo[window].number = true
  vim.wo[window].wrap = false
end

local function side_of(window)
  if window == base_window then
    return "base"
  elseif window == head_window then
    return "head"
  end
  return nil
end

local function buffer_of(side)
  return vim.api.nvim_win_get_buf(side == "base" and base_window or head_window)
end

local function current_file()
  return manifest.files[state.index]
end

-- A comment on the base side of a renamed file names the old path: its line numbers belong to that file.
local function path_for(file, side)
  return (side == "base" and file.oldPath) or file.path
end

local function belongs(comment, file)
  return comment.path == path_for(file, comment.side)
end

-- Comments -----------------------------------------------------------------------------------------------------

local function comments_in(file)
  local count = 0
  for _, comment in ipairs(state.comments) do
    if belongs(comment, file) then
      count = count + 1
    end
  end
  return count
end

local function render_list()
  local lines = {}
  for _, file in ipairs(manifest.files) do
    local count = comments_in(file)
    lines[#lines + 1] = file.status .. " " .. file.path .. (count > 0 and (" (" .. count .. ")") or "")
  end
  vim.bo[list_buffer].modifiable = true
  vim.api.nvim_buf_set_lines(list_buffer, 0, -1, false, lines)
  vim.bo[list_buffer].modifiable = false
  vim.api.nvim_buf_clear_namespace(list_buffer, ns, 0, -1)
  vim.api.nvim_buf_set_extmark(list_buffer, ns, state.index - 1, 0, { line_hl_group = "SmaltiReviewCurrent" })
  vim.api.nvim_win_set_cursor(list_window, { state.index, 0 })
end

local function render_comments()
  local file = current_file()
  for _, side in ipairs({ "base", "head" }) do
    vim.api.nvim_buf_clear_namespace(buffer_of(side), ns, 0, -1)
  end
  for _, comment in ipairs(state.comments) do
    if belongs(comment, file) then
      local buffer = buffer_of(comment.side)
      local last = math.min(comment["end"], vim.api.nvim_buf_line_count(buffer)) - 1
      vim.api.nvim_buf_set_extmark(buffer, ns, last, 0, {
        virt_lines = { { { "  ▎ " .. comment.text, "SmaltiReviewComment" } } },
      })
    end
  end
end

-- Written next to the draft and renamed over it: a Neovim that dies mid-write leaves the previous draft whole.
local function write_draft()
  vim.fn.mkdir(vim.fn.fnamemodify(manifest.draft, ":h"), "p", tonumber("700", 8))
  local draft = { version = 1, id = manifest.id, comments = state.comments }
  local temporary = manifest.draft .. ".tmp"
  if vim.fn.writefile({ vim.json.encode(draft) }, temporary) == 0 then
    vim.uv.fs_rename(temporary, manifest.draft)
  end
end

local function changed()
  write_draft()
  render_comments()
  render_list()
end

local function comment_at(line, side)
  local path = path_for(current_file(), side)
  for index, comment in ipairs(state.comments) do
    if comment.path == path and comment.side == side and comment.start <= line and line <= comment["end"] then
      return index, comment
    end
  end
  return nil
end

-- A one-line field in a float: Enter saves, Esc cancels; focus goes back to where it was.
local function ask(text, done)
  local origin = vim.api.nvim_get_current_win()
  local cursor = vim.api.nvim_win_get_cursor(origin)
  local buffer = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buffer, 0, -1, false, { text or "" })
  local width = math.min(72, vim.o.columns - 4)
  local window = vim.api.nvim_open_win(buffer, true, {
    relative = "editor", row = math.floor(vim.o.lines / 2) - 2, col = math.floor((vim.o.columns - width) / 2),
    width = width, height = 1, border = "rounded", title = " " .. S.commentTitle .. " ", style = "minimal",
  })
  local function close(value)
    vim.cmd("stopinsert")
    if vim.api.nvim_win_is_valid(window) then
      vim.api.nvim_win_close(window, true)
    end
    vim.api.nvim_set_current_win(origin)
    vim.api.nvim_win_set_cursor(origin, cursor)
    if value then
      done(value)
    end
  end
  vim.keymap.set({ "i", "n" }, "<CR>", function()
    local value = vim.trim(table.concat(vim.api.nvim_buf_get_lines(buffer, 0, -1, false), " "))
    close(value ~= "" and value or nil)
  end, { buffer = buffer })
  vim.keymap.set({ "i", "n" }, "<Esc>", function()
    close(nil)
  end, { buffer = buffer })
  vim.cmd("startinsert!")
end

local function add_comment(first, last)
  local side = side_of(vim.api.nvim_get_current_win())
  if not side or current_file().isBinary then
    return
  end
  local start, finish = math.min(first, last), math.max(first, last)
  local quote = vim.api.nvim_buf_get_lines(buffer_of(side), start - 1, finish, false)
  local path = path_for(current_file(), side)
  ask("", function(text)
    state.comments[#state.comments + 1] = {
      path = path, side = side, start = start, ["end"] = finish, quote = quote, text = text,
    }
    changed()
  end)
end

local function edit_comment()
  local side = side_of(vim.api.nvim_get_current_win())
  local index, comment = comment_at(vim.fn.line("."), side)
  if not index then
    return
  end
  ask(comment.text, function(text)
    state.comments[index].text = text
    changed()
  end)
end

local function delete_comment()
  local side = side_of(vim.api.nvim_get_current_win())
  local index = comment_at(vim.fn.line("."), side)
  if index then
    table.remove(state.comments, index)
    changed()
  end
end

-- Files --------------------------------------------------------------------------------------------------------

local function open(index)
  state.index = ((index - 1) % #manifest.files) + 1
  local file = current_file()
  vim.cmd("diffoff!")
  local filetype = vim.filetype.match({ filename = file.path })
  local base_lines, head_lines = {}, {}
  if file.isBinary then
    head_lines = { S.binary }
    filetype = nil
  else
    if file.status ~= "A" then
      base_lines = show(manifest.base, file.oldPath or file.path)
    end
    if file.status ~= "D" then
      head_lines = show(manifest.head, file.path)
    end
  end
  vim.api.nvim_win_set_buf(base_window, scratch(base_lines, filetype))
  vim.api.nvim_win_set_buf(head_window, scratch(head_lines, filetype))
  if not file.isBinary then
    for _, window in ipairs({ base_window, head_window }) do
      vim.api.nvim_win_call(window, function()
        vim.cmd("diffthis")
      end)
    end
  end
  render_comments()
  render_list()
  vim.api.nvim_set_current_win(head_window)
  vim.api.nvim_win_set_cursor(head_window, { 1, 0 })
end

-- Decisions ----------------------------------------------------------------------------------------------------

local function tell(action)
  vim.fn.system({ manifest.cli, "review", action, "--id", manifest.id })
  return vim.v.shell_error == 0
end

-- Leaving Neovim any other way than a decision (`:q`, `:qa!`, a crash of the UI) still tells Smalti the review was
-- closed, so ⌘K can reopen it.
local told = false
vim.api.nvim_create_autocmd("VimLeavePre", {
  callback = function()
    if not told then
      tell("close")
    end
  end,
})

local function decide(action)
  write_draft()
  if tell(action) then
    told = true
    vim.cmd("qa!")
  else
    vim.notify(S.sendFailed, vim.log.levels.ERROR)
  end
end

local function confirm(message, yes)
  local origin = vim.api.nvim_get_current_win()
  local buffer = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buffer, 0, -1, false, { message })
  local width = math.min(#message + 4, vim.o.columns - 4)
  local window = vim.api.nvim_open_win(buffer, true, {
    relative = "editor", row = math.floor(vim.o.lines / 2) - 1, col = math.floor((vim.o.columns - width) / 2),
    width = width, height = 1, border = "rounded", style = "minimal",
  })
  local function close()
    if vim.api.nvim_win_is_valid(window) then
      vim.api.nvim_win_close(window, true)
    end
    vim.api.nvim_set_current_win(origin)
  end
  vim.keymap.set("n", S.yesKey, function()
    close()
    yes()
  end, { buffer = buffer, nowait = true })
  for _, key in ipairs({ "n", "<Esc>", "q" }) do
    vim.keymap.set("n", key, close, { buffer = buffer, nowait = true })
  end
end

local function approve()
  local count = #state.comments
  if count == 0 then
    return decide("approve")
  end
  local template = count == 1 and S.confirmApproveOne or S.confirmApproveOther
  confirm((template:gsub("{count}", tostring(count))), function()
    decide("approve")
  end)
end

local function help()
  local lines = S.helpDetail
  local buffer = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buffer, 0, -1, false, lines)
  local width = 0
  for _, line in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(line) + 2)
  end
  local window = vim.api.nvim_open_win(buffer, true, {
    relative = "editor", row = 2, col = math.floor((vim.o.columns - width) / 2), width = width, height = #lines,
    border = "rounded", style = "minimal",
  })
  for _, key in ipairs({ "q", "<Esc>", "?" }) do
    vim.keymap.set("n", key, function()
      vim.api.nvim_win_close(window, true)
    end, { buffer = buffer, nowait = true })
  end
end

-- Keys (the ones the help line names) --------------------------------------------------------------------------

local function map(modes, key, action)
  vim.keymap.set(modes, key, action, { nowait = true, silent = true })
end

map("n", "<Tab>", function()
  open(state.index + 1)
end)
map("n", "<S-Tab>", function()
  open(state.index - 1)
end)
map("n", "c", function()
  local line = vim.fn.line(".")
  add_comment(line, line)
end)
map("x", "c", function()
  local first, last = vim.fn.line("v"), vim.fn.line(".")
  vim.cmd("normal! \27")
  add_comment(first, last)
end)
map("n", "x", delete_comment)
map("n", "e", edit_comment)
map("n", "S", function()
  decide("submit")
end)
map("n", "A", approve)
map("n", "q", function()
  told = tell("close")
  vim.cmd("qa!")
end)
map("n", "?", help)
vim.keymap.set("n", "<CR>", function()
  open(vim.fn.line("."))
end, { buffer = list_buffer })
vim.keymap.set("n", "<LeftRelease>", function()
  if vim.api.nvim_get_current_win() == list_window then
    open(vim.fn.line("."))
  end
end, { buffer = list_buffer })

-- What the tests read ------------------------------------------------------------------------------------------

function M.snapshot()
  local diff_windows, modifiable = 0, {}
  for _, window in ipairs({ base_window, head_window }) do
    if vim.wo[window].diff then
      diff_windows = diff_windows + 1
    end
    modifiable[#modifiable + 1] = vim.bo[vim.api.nvim_win_get_buf(window)].modifiable
  end
  return vim.json.encode({
    file = current_file().path,
    list = vim.api.nvim_buf_get_lines(list_buffer, 0, -1, false),
    statusline = vim.o.statusline,
    mouse = vim.o.mouse,
    diffWindows = diff_windows,
    modifiable = modifiable,
    comments = #state.comments,
    headLines = vim.api.nvim_buf_get_lines(buffer_of("head"), 0, -1, false),
  })
end

function M.baseLines()
  return vim.api.nvim_buf_get_lines(buffer_of("base"), 0, -1, false)
end

-- Startup settles the windows after this file runs: open the first file once it is done, so focus stays on it.
open(1)
vim.api.nvim_create_autocmd("VimEnter", {
  once = true,
  callback = function()
    vim.api.nvim_set_current_win(head_window)
    -- Keys typed before Neovim was ready were meant for something else: never let them decide the review.
    while vim.fn.getchar(0) ~= 0 do
    end
    vim.g.smalti_review_ready = true
  end,
})
