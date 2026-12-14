local M = {}

M.NAMESPACE = "straps_chartifier"
M.INSPECTION_NAMESPACE = "straps_chartifier_inspection"
M.FILETYPE = "strapschart"
M.HISTORY_LIMIT = 20

local api = vim.api
local charts = {}
local history = {}

local SERIES_COLORS = {
  { fg = "#5fafff", ctermfg = 75 }, { fg = "#ffaf5f", ctermfg = 215 },
  { fg = "#5fd75f", ctermfg = 77 }, { fg = "#ff5f87", ctermfg = 204 },
  { fg = "#af87ff", ctermfg = 141 }, { fg = "#5fd7d7", ctermfg = 80 },
  { fg = "#d7af00", ctermfg = 178 }, { fg = "#ff875f", ctermfg = 209 },
}

function M.define_highlights()
  for i, color in ipairs(SERIES_COLORS) do
    api.nvim_set_hl(0, "StrapsChartSeries" .. i, vim.tbl_extend("force", { default = true }, color))
  end
  api.nvim_set_hl(0, "StrapsChartAxis", { default = true, link = "Comment" })
  api.nvim_set_hl(0, "StrapsChartPositive", { default = true, link = "DiffAdd" })
  api.nvim_set_hl(0, "StrapsChartNegative", { default = true, link = "DiffDelete" })
  api.nvim_set_hl(0, "StrapsChartTitle", { default = true, link = "Title" })
  local heat = { "#141431", "#27244f", "#3b3068", "#573776", "#713b73", "#8d405f", "#a54c48", "#b95f31" }
  local heat_cterm = { 17, 18, 54, 55, 90, 125, 131, 130 }
  for i, bg in ipairs(heat) do
    api.nvim_set_hl(0, "StrapsChartHeat" .. i, { default = true, bg = bg, fg = "#ffffff", ctermbg = heat_cterm[i], ctermfg = 15 })
  end
end

function M.window(opts)
  opts = opts or {}
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    if charts[api.nvim_win_get_buf(win)] then return win, false end
  end
  local win = api.nvim_open_win(0, false, { win = -1, split = opts.split == "horizontal" and "below" or "right" })
  vim.wo[win].wrap = false
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].list = false
  return win, true
end

function M.text_width(win)
  local info = vim.fn.getwininfo(win)[1]
  return info.width - info.textoff
end

local function single_line(value)
  return type(value) == "string" and not value:find("[%z\r\n]")
end

local function integer(value)
  return type(value) == "number" and value >= 0 and value < math.huge and value % 1 == 0
end

local function byte_boundary(line, col)
  local byte = line:byte(col + 1)
  return not byte or byte < 128 or byte >= 192
end

local function valid_range(entry, lines)
  if type(entry) ~= "table" or not integer(entry.row) then return false end
  local line = lines[entry.row + 1]
  local a, b = entry.col_start, entry.col_end
  return line and integer(a) and integer(b) and a < b and b <= #line
    and byte_boundary(line, a) and byte_boundary(line, b)
end

local function candidate(rendered, opts, previous)
  assert(type(rendered) == "table" and vim.islist(rendered.lines), "chart lines must be an array")
  assert(#rendered.lines > 0, "chart lines must not be empty")
  for i, line in ipairs(rendered.lines) do
    assert(single_line(line), ("invalid chart line %d"):format(i))
  end
  assert(vim.islist(rendered.spans), "chart spans must be an array")
  local regions = rendered.regions
  if regions == nil then regions = {} end
  assert(vim.islist(regions), "chart regions must be an array")
  for i, span in ipairs(rendered.spans) do
    local group = type(span) == "table" and span.group
    assert(valid_range(span, rendered.lines) and type(group) == "string" and #group <= 200 and group:match("^[a-zA-Z0-9_@.%-]+$"),
      ("invalid chart span %d"):format(i))
  end
  local by_row = {}
  for i, region in ipairs(regions) do
    assert(valid_range(region, rendered.lines) and single_line(region.text) and region.text ~= ""
      and (region.label == nil or single_line(region.label)), ("invalid chart region %d"):format(i))
    local row = by_row[region.row] or {}
    row[#row + 1] = { col_start = region.col_start, col_end = region.col_end, text = region.text, label = region.label }
    by_row[region.row] = row
  end
  assert(opts.title == nil or single_line(opts.title), "invalid chart title")
  assert(opts.highlight == nil or type(opts.highlight) == "boolean", "invalid chart highlight option")
  assert(opts.cwd == nil or (single_line(opts.cwd) and opts.cwd:sub(1, 1) == "/"), "invalid chart cwd")
  assert(opts.toggle_scale == nil or type(opts.toggle_scale) == "function", "invalid chart toggle_scale option")
  local title = opts.title or (previous and previous.title) or ""
  local highlight = opts.highlight
  if highlight == nil then highlight = not previous or previous.highlight end
  return {
    lines = rendered.lines, spans = rendered.spans, regions = by_row, title = title,
    highlight = highlight, cwd = opts.cwd or (previous and previous.cwd) or vim.fn.getcwd(),
    toggle_scale = opts.toggle_scale or (previous and previous.toggle_scale),
  }
end

local function data_at_cursor(b, win, chart)
  local matches = {}
  if not chart or api.nvim_win_get_buf(win) ~= b then return matches end
  local pos = api.nvim_win_get_cursor(win)
  local row = pos[1] - 1
  for _, region in ipairs(chart.regions[row] or {}) do
    if region.col_start <= pos[2] and pos[2] < region.col_end then matches[#matches + 1] = region end
  end
  return matches, row
end

local function paint_inspection(b, ns, win, chart)
  local matches, row = data_at_cursor(b, win, chart)
  if #matches == 0 then return end
  local lines = {}
  for i, region in ipairs(matches) do lines[i] = { { region.text, "Comment" } } end
  api.nvim_buf_set_extmark(b, ns, row, 0, { virt_lines = lines })
  if api.nvim__ns_set then api.nvim__ns_set(ns, { wins = { win } }) end
end

local function inspect(b, win)
  local ns = api.nvim_create_namespace(M.INSPECTION_NAMESPACE)
  api.nvim_buf_clear_namespace(b, ns, 0, -1)
  paint_inspection(b, ns, win, charts[b])
end

local function local_target(label, cwd)
  if not label or label == "" or label:find("[%c]") or label:match("^%a[%w+.-]*://") then return end
  local function existing(path)
    path = path:sub(1, 1) == "/" and path or (cwd .. "/" .. path)
    local stat = vim.uv.fs_stat(path)
    if stat and stat.type == "file" then return path end
  end
  local whole = existing(label)
  if whole then return whole, 1 end
  local path, lnum = label:match("^(.+):(%d+)$")
  lnum = tonumber(lnum)
  if lnum and lnum >= 1 and lnum <= 2147483647 then return existing(path), lnum end
end

local function jump(b)
  local win = api.nvim_get_current_win()
  local chart = charts[b]
  for _, region in ipairs(data_at_cursor(b, win, chart)) do
    local path, lnum = local_target(region.label, chart.cwd)
    if path then
      local target = vim.fn.bufadd(path)
      if pcall(vim.fn.bufload, target) and api.nvim_buf_is_loaded(target) and lnum <= api.nvim_buf_line_count(target) then
        api.nvim_win_set_buf(win, target)
        api.nvim_win_set_cursor(win, { lnum, 0 })
        return
      end
    end
  end
end

local function caption(win, chart)
  local title = chart.title:gsub("%%", "%%%%")
  vim.wo[win].winbar = title == "" and "g? keys" or (title .. " %=g? keys")
end

local function key_reference()
  vim.notify(table.concat({
    "Chart keys",
    "Move cursor over a plotted value to inspect it.",
    "gf / Enter  Open the first local file or line at the cursor.",
    "gl / gL     Switch the y / x axis between linear and log10 (line, scatter, stairs).",
    ":ls and :buffer {number}  List and reopen retained charts.",
  }, "\n"), vim.log.levels.INFO)
end

local function toggle(b, axis)
  local chart = charts[b]
  if not chart or not chart.toggle_scale then
    vim.notify("straps_chartifier: this chart cannot be redrawn", vim.log.levels.WARN)
    return
  end
  chart.toggle_scale(axis)
end

local function configure_buffer(b)
  api.nvim_create_autocmd({ "CursorMoved", "BufEnter", "WinEnter" }, { buffer = b, callback = function()
    local win = api.nvim_get_current_win()
    caption(win, charts[b])
    inspect(b, win)
  end })
  api.nvim_create_autocmd({ "BufLeave", "WinLeave" }, { buffer = b, callback = function(event)
    api.nvim_buf_clear_namespace(b, api.nvim_create_namespace(M.INSPECTION_NAMESPACE), 0, -1)
    if event.event == "BufLeave" then vim.wo.winbar = "" end
  end })
  api.nvim_create_autocmd("BufWipeout", { buffer = b, callback = function()
    vim.schedule(function()
      if not api.nvim_buf_is_valid(b) then charts[b] = nil end
    end)
  end })
  vim.keymap.set("n", "gf", function() jump(b) end, { buffer = b, desc = "Jump to chart datum file" })
  vim.keymap.set("n", "<CR>", function() jump(b) end, { buffer = b, desc = "Jump to chart datum file" })
  vim.keymap.set("n", "g?", key_reference, { buffer = b, desc = "List chart keys and commands" })
  vim.keymap.set("n", "gl", function() toggle(b, "y") end, { buffer = b, desc = "Switch the chart y axis between linear and log10" })
  vim.keymap.set("n", "gL", function() toggle(b, "x") end, { buffer = b, desc = "Switch the chart x axis between linear and log10" })
end

local function paint(b, chart, ids)
  if not chart.highlight then return end
  local ns = api.nvim_create_namespace(M.NAMESPACE)
  for _, span in ipairs(chart.spans) do
    ids[#ids + 1] = api.nvim_buf_set_extmark(b, ns, span.row, span.col_start,
      { end_col = span.col_end, hl_group = span.group })
  end
end

local function stage(chart)
  local scratch = api.nvim_create_buf(false, true)
  local ok, err = pcall(function()
    api.nvim_buf_set_lines(scratch, 0, -1, true, chart.lines)
    paint(scratch, chart, {})
  end)
  api.nvim_buf_delete(scratch, { force = true })
  if not ok then error(err, 0) end
end

local function restore_marks(b, ns, marks)
  for _, mark in ipairs(marks) do
    local id, row, col, details = unpack(mark)
    api.nvim_buf_set_extmark(b, ns, row, col, {
      id = id, end_row = details.end_row, end_col = details.end_col, hl_group = details.hl_group,
      virt_lines = details.virt_lines,
    })
  end
end

local function reserve(win)
  local live = {}
  for _, buf in ipairs(history) do
    if charts[buf] and api.nvim_buf_is_valid(buf) then live[#live + 1] = buf end
  end
  history = live
  if #history < M.HISTORY_LIMIT then return end
  local previous
  for i, buf in ipairs(history) do
    local wins = vim.fn.win_findbuf(buf)
    if #wins == 0 then return i end
    if #wins == 1 and wins[1] == win then previous = i end
  end
  assert(previous, "chart history is full; close a chart window before opening a new chart")
  return previous
end

local function fill(win, chart)
  local evict = reserve(win)
  M.define_highlights()
  local old = api.nvim_win_get_buf(win)
  local old_winbar = vim.wo[win].winbar
  local b = api.nvim_create_buf(false, true)
  local ok, err = pcall(function()
    vim.bo[b].bufhidden = "hide"
    vim.bo[b].undolevels = -1
    api.nvim_buf_set_lines(b, 0, -1, false, chart.lines)
    chart.ids = {}
    paint(b, chart, chart.ids)
    chart.lines, chart.spans = nil, nil
    vim.bo[b].modifiable = false
    vim.bo[b].modified = false
    local base = "straps://chart/" .. b
    local name, suffix = base, 0
    while vim.fn.bufexists(name) == 1 do
      suffix = suffix + 1
      name = base .. "-" .. suffix
    end
    api.nvim_buf_set_name(b, name)
    charts[b] = chart
    configure_buffer(b)
    vim.bo[b].filetype = M.FILETYPE
    api.nvim_win_set_buf(win, b)
    caption(win, chart)
    vim.bo[b].buflisted = true
    if evict then api.nvim_buf_delete(history[evict], { force = true }) end
  end)
  if not ok then
    if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == b then pcall(api.nvim_win_set_buf, win, old) end
    if api.nvim_buf_is_valid(b) then pcall(api.nvim_buf_delete, b, { force = true }) end
    if api.nvim_win_is_valid(win) then vim.wo[win].winbar = old_winbar end
    error(err, 0)
  end
  if evict then table.remove(history, evict) end
  history[#history + 1] = b
  return b
end

function M.fill(win, rendered, opts)
  return fill(win, candidate(rendered, opts or {}))
end

function M.open(rendered, opts)
  opts = opts or {}
  local chart = candidate(rendered, opts)
  local win, created = M.window(opts)
  local ok, b = pcall(fill, win, chart)
  if not ok then
    if created and api.nvim_win_is_valid(win) then pcall(api.nvim_win_close, win, true) end
    error(b, 0)
  end
  return b, win
end

function M.update(b, rendered, opts)
  local previous = charts[b]
  assert(previous and api.nvim_buf_is_loaded(b), "invalid chart buffer")
  local chart = candidate(rendered, opts or {}, previous)
  M.define_highlights()
  stage(chart)
  local ns = api.nvim_create_namespace(M.NAMESPACE)
  local inspection_ns = api.nvim_create_namespace(M.INSPECTION_NAMESPACE)
  local lines = api.nvim_buf_get_lines(b, 0, -1, true)
  local old_marks = api.nvim_buf_get_extmarks(b, ns, 0, -1, { details = true })
  local old_inspection = api.nvim_buf_get_extmarks(b, inspection_ns, 0, -1, { details = true })
  local modifiable, modified = vim.bo[b].modifiable, vim.bo[b].modified
  local cursors = {}
  for _, win in ipairs(vim.fn.win_findbuf(b)) do cursors[win] = api.nvim_win_get_cursor(win) end
  local function restore_cursors()
    local count = api.nvim_buf_line_count(b)
    for win, pos in pairs(cursors) do
      if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == b then
        api.nvim_win_set_cursor(win, { math.min(pos[1], count), pos[2] })
      end
    end
  end
  chart.ids = {}
  local replaced = false
  vim.bo[b].modifiable = true
  local ok, err = pcall(function()
    api.nvim_buf_set_lines(b, 0, -1, true, chart.lines)
    replaced = true
    paint(b, chart, chart.ids)
    restore_cursors()
    api.nvim_buf_clear_namespace(b, inspection_ns, 0, -1)
    local current = api.nvim_get_current_win()
    if api.nvim_win_get_buf(current) == b then paint_inspection(b, inspection_ns, current, chart) end
  end)
  local restored, restore_err = true, nil
  if not ok and replaced then
    restored, restore_err = pcall(function()
      for _, id in ipairs(chart.ids) do api.nvim_buf_del_extmark(b, ns, id) end
      api.nvim_buf_set_lines(b, 0, -1, true, lines)
      restore_marks(b, ns, old_marks)
      api.nvim_buf_clear_namespace(b, inspection_ns, 0, -1)
      restore_marks(b, inspection_ns, old_inspection)
      restore_cursors()
    end)
  end
  vim.bo[b].modifiable = not ok and modifiable or false
  vim.bo[b].modified = not ok and modified or false
  if not restored then error(tostring(err) .. "; chart rollback failed: " .. tostring(restore_err), 0) end
  if not ok then error(err, 0) end
  for _, id in ipairs(previous.ids) do api.nvim_buf_del_extmark(b, ns, id) end
  chart.lines, chart.spans = nil, nil
  charts[b] = chart
  for win in pairs(cursors) do
    if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == b then caption(win, chart) end
  end
  return b
end

return M
