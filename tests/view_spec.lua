dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")

local view = require("straps_chartifier.view")
local api = vim.api
local buf_lines = function(b) return api.nvim_buf_get_lines(b, 0, -1, false) end
local ns = api.nvim_create_namespace(view.NAMESPACE)
local inspection_ns = api.nvim_create_namespace(view.INSPECTION_NAMESPACE)

local RENDERED = {
  lines = { "Title", "a │██ 2", "b │█  1" },
  spans = {
    { row = 0, col_start = 0, col_end = 5, group = "StrapsChartTitle" },
    { row = 1, col_start = #"a │", col_end = #"a │██", group = "StrapsChartSeries1" },
    { row = 2, col_start = #"b │", col_end = #"b │█", group = "StrapsChartSeries2" },
  },
}

local function marks(b, namespace)
  return api.nvim_buf_get_extmarks(b, namespace or ns, 0, -1, { details = true })
end

local function cursor(col)
  api.nvim_win_set_cursor(0, { 1, col })
  api.nvim_exec_autocmds("CursorMoved", { buffer = api.nvim_get_current_buf() })
end

local function inspected(b)
  local mark = marks(b, inspection_ns)[1]
  if not mark then return end
  return vim.tbl_map(function(line) return line[1][1] end, mark[4].virt_lines)
end

local function observed_lines(b)
  local events = {}
  assert.is_true(api.nvim_buf_attach(b, false, { on_lines = function()
    events[#events + 1] = buf_lines(b)
  end }))
  return events
end

local function mapping(lhs)
  for _, map in ipairs(api.nvim_buf_get_keymap(0, "n")) do
    if map.lhs == lhs then return map.callback() end
  end
  error("missing chart mapping " .. lhs)
end

local function inject(key, should_fail, fn)
  local original = api[key]
  api[key] = function(...)
    if should_fail(...) then error("injected failure") end
    return original(...)
  end
  local ok, err = pcall(fn)
  api[key] = original
  assert.is_false(ok)
  assert.matches("injected failure", tostring(err), 1, true)
end

local function with_files(files, fn)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir)
  for name, lines in pairs(files) do vim.fn.writefile(lines, dir .. "/" .. name) end
  local ok, err = pcall(fn, dir)
  vim.fn.delete(dir, "rf")
  if not ok then error(err, 0) end
end

describe("chart view", function()
  after_each(function()
    vim.cmd("tabonly!")
    vim.cmd("only!")
    vim.cmd("enew!")
    for _, buf in ipairs(api.nvim_list_bufs()) do
      if vim.bo[buf].filetype == view.FILETYPE then api.nvim_buf_delete(buf, { force = true }) end
    end
  end)

  it("opens a listed scratch buffer in a vertical split without moving focus", function()
    local focus = api.nvim_get_current_win()
    local before = #api.nvim_list_wins()
    local b, win = view.open(RENDERED, { title = "100%" })
    assert.equals(focus, api.nvim_get_current_win())
    assert.equals(before + 1, #api.nvim_list_wins())
    assert.equals(b, api.nvim_win_get_buf(win))
    assert.equals("nofile", vim.bo[b].buftype)
    assert.equals("hide", vim.bo[b].bufhidden)
    assert.is_true(vim.bo[b].buflisted)
    assert.is_false(vim.bo[b].modifiable)
    assert.is_false(vim.bo[b].swapfile)
    assert.equals(view.FILETYPE, vim.bo[b].filetype)
    assert.same(RENDERED.lines, buf_lines(b))
    assert.matches("^straps://chart/%d+$", api.nvim_buf_get_name(b))
    assert.equals("100%% %=g? keys", vim.wo[win].winbar)
    assert.is_false(vim.wo[win].wrap)
    assert.equals("row", vim.fn.winlayout()[1])
  end)

  it("lists chart keys and shows the hint only while the chart is visible", function()
    local other = api.nvim_get_current_buf()
    local b, win = view.open(RENDERED)
    api.nvim_set_current_win(win)
    local caption = function() return vim.wo[win].winbar end
    assert.equals("g? keys", caption())
    local notified, notify = nil, vim.notify
    vim.notify = function(text) notified = text end
    local ok, err = pcall(mapping, "g?")
    vim.notify = notify
    assert.is_true(ok, tostring(err))
    assert.is_true(notified:find("Move cursor", 1, true) ~= nil)
    assert.is_true(notified:find("gf / Enter", 1, true) ~= nil)
    assert.is_true(notified:find(":ls and :buffer {number}", 1, true) ~= nil)
    api.nvim_win_set_buf(win, other)
    assert.equals("", caption())
    assert.is_nil(vim.iter(api.nvim_buf_get_keymap(other, "n")):find(function(map) return map.lhs == "g?" end))
    api.nvim_win_set_buf(win, b)
    assert.equals("g? keys", caption())
  end)

  it("places legacy highlight groups over UTF-8 byte ranges", function()
    local b = view.open(RENDERED)
    local got = marks(b)
    assert.equals(#RENDERED.spans, #got)
    for i, m in ipairs(got) do
      local span = RENDERED.spans[i]
      assert.same({ span.row, span.col_start, span.col_end, span.group }, { m[2], m[3], m[4].end_col, m[4].hl_group })
    end
  end)

  it("retains same-title charts with unique names and reuses only the tab-local window", function()
    local focus = api.nvim_get_current_win()
    local tab = api.nvim_get_current_tabpage()
    local original, win = view.open(RENDERED, { title = "Same" })
    local original_name = api.nvim_buf_get_name(original)
    vim.cmd("tabnew")
    local other, other_win = view.open(RENDERED, { title = "Same" })
    api.nvim_set_current_tabpage(tab)
    local b, reused = view.open({ lines = { "Changed" }, spans = {} }, { title = "Same" })
    assert.equals(win, reused)
    assert.equals(focus, api.nvim_get_current_win())
    assert.equals(b, api.nvim_win_get_buf(win))
    assert.equals(other, api.nvim_win_get_buf(other_win))
    assert.equals(original_name, api.nvim_buf_get_name(original))
    assert.are_not.equals(original_name, api.nvim_buf_get_name(b))
    assert.are_not.equals(api.nvim_buf_get_name(other), api.nvim_buf_get_name(b))
    assert.same(RENDERED.lines, buf_lines(original))
    api.nvim_win_close(win, true)
    assert.is_true(vim.bo[b].buflisted)
    assert.same({ "Changed" }, buf_lines(b))
  end)

  it("evicts the oldest hidden chart when history reaches its cap", function()
    local buffers = {}
    for i = 1, view.HISTORY_LIMIT + 1 do buffers[i] = view.open(RENDERED) end
    assert.is_false(api.nvim_buf_is_valid(buffers[1]))
    for i = 2, #buffers do assert.is_true(vim.bo[buffers[i]].buflisted) end
  end)

  it("keeps a renamed chart inspectable and eligible for history eviction", function()
    local rendered = vim.deepcopy(RENDERED)
    rendered.regions = { { row = 0, col_start = 0, col_end = 1, text = "renamed datum" } }
    local b, win = view.open(rendered, { title = "Renamed" })
    api.nvim_set_current_win(win)
    local old_name = api.nvim_buf_get_name(b)
    local wipe = api.nvim_get_autocmds({ buffer = b, event = "BufWipeout" })[1].callback
    api.nvim_create_autocmd("BufFilePre", { buffer = b, once = true, callback = function()
      wipe({ buf = b, event = "BufWipeout" })
    end })
    vim.cmd.file("straps://chart/renamed")
    local ready = false
    vim.schedule(function() ready = true end)
    assert.is_true(vim.wait(1000, function() return ready end))
    assert.is_true(api.nvim_buf_is_valid(b))
    assert.are_not.equals(old_name, api.nvim_buf_get_name(b))
    assert.equals(b, view.update(b, rendered))
    cursor(0)
    assert.same({ "renamed datum" }, inspected(b))
    assert.equals("Renamed %=g? keys", vim.wo[win].winbar)
    local _, reused = view.open(RENDERED)
    assert.equals(win, reused)
    for _ = 3, view.HISTORY_LIMIT do view.open(RENDERED) end
    assert.is_true(api.nvim_buf_is_valid(b))
    view.open(RENDERED)
    assert.is_false(api.nvim_buf_is_valid(b))
  end)

  it("validates malformed spans and regions before opening even with highlights disabled", function()
    local buffers, wins = #api.nvim_list_bufs(), #api.nvim_list_wins()
    local bad_spans = {
      { row = 5, col_start = 0, col_end = 1, group = "X" },
      { row = 0, col_start = 1, col_end = 3, group = "X" },
      { row = 0, col_start = 0, col_end = 4, group = "X" },
      { row = 0, col_start = 0, col_end = 3, group = {} },
    }
    for _, span in ipairs(bad_spans) do
      assert.has_error(function() view.open({ lines = { "█" }, spans = { span } }, { highlight = false }) end)
    end
    assert.has_error(function()
      view.open({ lines = { "█" }, spans = {}, regions = { { row = 0, col_start = 0, col_end = 3 } } })
    end)
    assert.has_error(function() view.open({ lines = { "a\nb" }, spans = {} }) end)
    assert.has_error(function() view.open({ lines = { "a" }, spans = {}, regions = { [2] = {} } }) end)
    assert.equals(buffers, #api.nvim_list_bufs())
    assert.equals(wins, #api.nvim_list_wins())
  end)

  it("keeps the existing chart when installing a new buffer fails", function()
    local original, win = view.open(RENDERED, { title = "Restore" })
    local focus = api.nvim_get_current_win()
    local count = #api.nvim_list_bufs()
    local name = api.nvim_buf_get_name(original)
    inject("nvim_win_set_buf", function() return true end, function()
      view.fill(win, RENDERED, { title = "Replacement" })
    end)
    assert.equals(original, api.nvim_win_get_buf(win))
    assert.equals(name, api.nvim_buf_get_name(original))
    assert.equals("Restore %=g? keys", vim.wo[win].winbar)
    assert.equals(focus, api.nvim_get_current_win())
    assert.equals(count, #api.nvim_list_bufs())
    assert.same(RENDERED.lines, buf_lines(original))
  end)

  it("opens a horizontal split with highlights disabled", function()
    local b, win = view.open(RENDERED, { split = "horizontal", highlight = false })
    local layout = vim.fn.winlayout()
    assert.equals("col", layout[1])
    assert.equals(win, layout[2][#layout[2]][2])
    assert.equals(0, #marks(b))
  end)

  it("defines defaults so a colorscheme can override the groups", function()
    view.open(RENDERED)
    for i = 1, 8 do
      local hl = api.nvim_get_hl(0, { name = "StrapsChartSeries" .. i })
      assert.is_number(hl.fg)
      assert.is_number(hl.ctermfg)
    end
    assert.equals("Comment", api.nvim_get_hl(0, { name = "StrapsChartAxis" }).link)
    assert.equals("DiffAdd", api.nvim_get_hl(0, { name = "StrapsChartPositive" }).link)
    assert.equals("DiffDelete", api.nvim_get_hl(0, { name = "StrapsChartNegative" }).link)
    assert.equals("Title", api.nvim_get_hl(0, { name = "StrapsChartTitle" }).link)
    api.nvim_set_hl(0, "StrapsChartSeries1", { fg = "#000000" })
    view.define_highlights()
    assert.equals(0, api.nvim_get_hl(0, { name = "StrapsChartSeries1" }).fg)
  end)

  it("inspects all overlaps in input order and clears outside a datum", function()
    local b, win = view.open({
      lines = { "a │██  tail" }, spans = {}, regions = {
        { row = 0, col_start = #"a │", col_end = #"a │█", text = "exact: 2.017" },
        { row = 0, col_start = #"a │", col_end = #"a │██", text = "overlap: 0.123" },
      },
    }, { highlight = false })
    api.nvim_set_current_win(win)
    cursor(#"a ")
    assert.is_nil(inspected(b))
    cursor(#"a │")
    assert.same({ "exact: 2.017", "overlap: 0.123" }, inspected(b))
    cursor(#"a │█")
    assert.same({ "overlap: 0.123" }, inspected(b))
    assert.equals(1, #marks(b, inspection_ns))
    cursor(#"a │██")
    assert.is_nil(inspected(b))
  end)

  it("jumps only on gf or Enter to an explicit local file in the saved cwd", function()
    with_files({ ["file with space"] = { "one", "two" }, ["literal:2"] = { "one", "two" }, ["unreadable"] = { "one" } }, function(dir)
      api.nvim_create_autocmd("BufReadCmd", { pattern = dir .. "/unreadable", once = true, callback = function()
        error("injected read failure")
      end })
      local b, win = view.open({
        lines = { "abcdef" }, spans = {}, regions = {
          { row = 0, col_start = 0, col_end = 1, text = "remote", label = "https://example.org/x:2" },
          { row = 0, col_start = 0, col_end = 1, text = "past EOF", label = "file with space:99" },
          { row = 0, col_start = 0, col_end = 1, text = "unreadable", label = "unreadable" },
          { row = 0, col_start = 0, col_end = 1, text = "exact", label = "file with space:2" },
          { row = 0, col_start = 0, col_end = 1, text = "later match", label = "literal:2" },
          { row = 0, col_start = 1, col_end = 2, text = "exact", label = "literal:2" },
          { row = 0, col_start = 2, col_end = 3, text = "file with space:2", label = "https://example.org/x:2" },
          { row = 0, col_start = 3, col_end = 4, text = "exact", label = "file with space:99" },
          { row = 0, col_start = 4, col_end = 5, text = "file with space:2" },
        },
      }, { cwd = dir })
      api.nvim_set_current_win(win)
      cursor(0)
      assert.equals(b, api.nvim_get_current_buf())
      mapping("gf")
      assert.equals(dir .. "/file with space", api.nvim_buf_get_name(0))
      assert.same({ 2, 0 }, api.nvim_win_get_cursor(win))
      api.nvim_win_set_buf(win, b)
      cursor(1)
      mapping("<CR>")
      assert.equals(dir .. "/literal:2", api.nvim_buf_get_name(0))
      assert.same({ 1, 0 }, api.nvim_win_get_cursor(win))
      api.nvim_win_set_buf(win, b)
      for col = 2, 5 do
        cursor(col)
        mapping("gf")
        assert.equals(b, api.nvim_get_current_buf())
      end
    end)
  end)

  it("updates a hidden buffer in place without changing focus or opening windows", function()
    local old, win = view.open(RENDERED)
    local shown = view.open(RENDERED)
    local focus, count = api.nvim_get_current_win(), #api.nvim_list_wins()
    local replacement = { lines = { "Y" }, spans = { { row = 0, col_start = 0, col_end = 1, group = "StrapsChartAxis" } } }
    local events = observed_lines(old)
    assert.equals(old, view.update(old, replacement, { title = "Updated" }))
    assert.same({ replacement.lines }, events)
    assert.equals(shown, api.nvim_win_get_buf(win))
    assert.equals(focus, api.nvim_get_current_win())
    assert.equals(count, #api.nvim_list_wins())
    assert.same(replacement.lines, buf_lines(old))
    assert.equals(1, #marks(old))
    assert.same({ 0, 0, 1, "StrapsChartAxis" }, { marks(old)[1][2], marks(old)[1][3], marks(old)[1][4].end_col, marks(old)[1][4].hl_group })
    api.nvim_set_current_win(win)
    api.nvim_win_set_buf(win, old)
    assert.equals("Updated %=g? keys", vim.wo[win].winbar)
  end)

  it("does not publish malformed or failed staged updates", function()
    local b = view.open(RENDERED, { title = "Old" })
    local events, before = observed_lines(b), marks(b)
    local count = #api.nvim_list_bufs()
    assert.has_error(function() view.update(b, { lines = { "A" }, spans = {}, regions = { false } }) end)
    inject("nvim_buf_set_extmark", function(buf, namespace) return buf ~= b and namespace == ns end,
      function() view.update(b, RENDERED, { title = "Broken" }) end)
    assert.same({}, events)
    assert.same(RENDERED.lines, buf_lines(b))
    assert.same(before, marks(b))
    assert.equals(count, #api.nvim_list_bufs())
  end)

  for _, failed_namespace in ipairs({ ns, inspection_ns }) do
    local kind = failed_namespace == ns and "highlight" or "inspection"
    it("restores the visible chart if a target " .. kind .. " mark fails", function()
      local old = vim.deepcopy(RENDERED)
      old.regions = { { row = 2, col_start = 0, col_end = 2, text = "old datum" } }
      local replacement = {
        lines = { "Replacement" },
        spans = {
          { row = 0, col_start = 0, col_end = 1, group = "StrapsChartAxis" },
          { row = 0, col_start = 1, col_end = 2, group = "StrapsChartSeries1" },
        },
        regions = { { row = 0, col_start = 0, col_end = 2, text = "new datum" } },
      }
      local b, win = view.open(old, { title = "Old" })
      api.nvim_set_current_win(win)
      api.nvim_win_set_cursor(win, { 3, 1 })
      api.nvim_exec_autocmds("CursorMoved", { buffer = b })
      local events = observed_lines(b)
      local before, inspection_before = marks(b), marks(b, inspection_ns)
      inject("nvim_buf_set_extmark", function(buf, namespace, _, col, opts)
        return buf == b and namespace == failed_namespace and not opts.id and (namespace == inspection_ns or col == 1)
      end, function() view.update(b, replacement, { title = "Broken" }) end)
      assert.same({ replacement.lines, old.lines }, events)
      assert.same(old.lines, buf_lines(b))
      assert.same(before, marks(b))
      assert.same(inspection_before, marks(b, inspection_ns))
      assert.same({ 3, 1 }, api.nvim_win_get_cursor(win))
      api.nvim_exec_autocmds("CursorMoved", { buffer = b })
      assert.same({ "old datum" }, inspected(b))
      assert.equals("Old %=g? keys", vim.wo[win].winbar)
      assert.equals(win, api.nvim_get_current_win())
      assert.is_false(vim.bo[b].modifiable)
      assert.is_false(vim.bo[b].modified)
    end)
  end

  it("updates the visible caption and region and can turn highlights off", function()
    local b, win = view.open(RENDERED)
    api.nvim_set_current_win(win)
    cursor(2)
    local replacement = {
      lines = { "X" }, spans = { { row = 0, col_start = 0, col_end = 1, group = "StrapsChartAxis" } },
      regions = { { row = 0, col_start = 0, col_end = 1, text = "new datum" } },
    }
    assert.equals(b, view.update(b, replacement, { title = "Updated", highlight = false }))
    assert.same(replacement.lines, buf_lines(b))
    assert.equals(0, #marks(b))
    assert.same({ "new datum" }, inspected(b))
    assert.equals("Updated %=g? keys", vim.wo[win].winbar)
    assert.equals(win, api.nvim_get_current_win())
  end)
end)

describe("scale toggle keys", function()
  it("call the latest chart's toggle_scale after an update and warn without one", function()
    local calls = {}
    local win = api.nvim_get_current_win()
    local b = view.fill(win, RENDERED, { toggle_scale = function(axis) calls[#calls + 1] = axis end })
    view.update(b, RENDERED)
    mapping("gl")
    mapping("gL")
    assert.same({ "y", "x" }, calls)
    local seen = {}
    local saved = vim.notify
    vim.notify = function(msg, level) seen[#seen + 1] = { msg, level } end
    local plain = view.fill(win, RENDERED, {})
    assert.equals(plain, api.nvim_get_current_buf())
    mapping("gl")
    vim.notify = saved
    assert.same({ { "straps_chartifier: this chart cannot be redrawn", vim.log.levels.WARN } }, seen)
  end)

  it("rejects a toggle_scale that is not a function", function()
    assert.has_error(function() view.fill(api.nvim_get_current_win(), RENDERED, { toggle_scale = "y" }) end,
      "invalid chart toggle_scale option")
  end)
end)
