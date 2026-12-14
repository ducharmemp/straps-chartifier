-- Run: busted tests/toggle_spec.lua

local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")

local straps = require("straps").setup({})
straps.config.session_dir = vim.fn.tempname()

vim.g.loaded_straps = nil
vim.cmd("source " .. vim.fn.fnameescape(H.straps_root .. "/plugin/straps.lua"))
vim.g.loaded_straps_chartifier = nil
vim.cmd("source " .. vim.fn.fnameescape(H.root .. "/plugin/straps_chartifier.lua"))
local chartifier = require("straps_chartifier")
local api = vim.api

local function chart_win()
  for _, w in ipairs(api.nvim_list_wins()) do
    if vim.bo[api.nvim_win_get_buf(w)].filetype == "strapschart" then return w end
  end
end

local function lines()
  return api.nvim_buf_get_lines(api.nvim_win_get_buf(chart_win()), 0, -1, false)
end

local function text()
  return table.concat(lines(), "\n")
end

local notes
local saved_notify = vim.notify

local function press(lhs)
  local win, previous = chart_win(), api.nvim_get_current_win()
  api.nvim_set_current_win(win)
  local found
  for _, map in ipairs(api.nvim_buf_get_keymap(0, "n")) do
    if map.lhs == lhs then found = map end
  end
  assert(found, "missing chart mapping " .. lhs)
  found.callback()
  if api.nvim_win_is_valid(previous) then api.nvim_set_current_win(previous) end
end

local CTX

local function open(input)
  local result = chartifier.show_chart(input, CTX)
  return assert(result:match("chart_id=(%d+)"), result), result
end

local function growth(extra)
  return vim.tbl_extend("force", { kind = "line", width = 60, ticks = 3, labels = { "a", "b", "c" },
    series = { { name = "s", values = { 1, 10, 1000 } } } }, extra or {})
end

describe("log/linear toggle keys", function()
  before_each(function()
    CTX = { bufnr = api.nvim_create_buf(false, true) }
    notes = {}
    vim.notify = function(msg, level) notes[#notes + 1] = { msg, level } end
  end)
  after_each(function()
    vim.notify = saved_notify
    local win = chart_win()
    if win then api.nvim_win_close(win, true) end
    api.nvim_buf_delete(CTX.bufnr, { force = true })
  end)

  it("switches the y axis to log10 and back", function()
    local id = open(growth())
    assert.matches("500.5", text(), 1, true)
    press("gl")
    assert.same({}, notes)
    assert.matches("31.62", text(), 1, true)
    assert.is_nil(text():find("500.5", 1, true))
    press("gl")
    assert.matches("500.5", text(), 1, true)
    local result = chartifier.show_chart({ chart_id = id, update = "append_points", labels = { "d" },
      series = { { values = { 5 } } } }, CTX)
    assert.is_nil(result:find("axis", 1, true))
  end)

  it("switches a numeric x axis with gL", function()
    open({ kind = "line", width = 60, ticks = 3, series = { { x = { 1, 100, 10000 }, values = { 1, 2, 3 } } } })
    assert.matches("5000.5", text(), 1, true)
    press("gL")
    assert.same({}, notes)
    assert.matches(" 100 ", text(), 1, true)
    assert.is_nil(text():find("5000.5", 1, true))
  end)

  it("refuses with a warning and leaves the chart unchanged", function()
    local cases = {
      { growth({ series = { { values = { 0, 10, 1000 } } } }), "gl", "cannot switch y to log10: series[1].values[1] must be positive" },
      { growth({ zero_y = true }), "gl", "cannot switch y to log10: zero_y cannot be used with yscale=log10" },
      { growth(), "gL", "cannot switch x to log10: xscale=log10 requires numeric x" },
      { { kind = "bar", labels = { "a" }, series = { { values = { 1 } } } }, "gl",
        "cannot switch y to log10: yscale is only supported for line, scatter and stairs" },
    }
    for _, case in ipairs(cases) do
      notes = {}
      open(case[1])
      local before = lines()
      press(case[2])
      assert.same(before, lines())
      assert.equals(1, #notes)
      assert.matches("straps_chartifier: " .. case[3], notes[1][1], 1, true)
      assert.equals(vim.log.levels.WARN, notes[1][2])
    end
  end)

  it("keeps the provenance line when redrawing a source chart", function()
    local path = vim.fn.tempname() .. ".csv"
    vim.fn.writefile({ "n,v", "a,1", "b,100" }, path)
    open({ kind = "line", source = { format = "csv", path = path, label = "n", values = { "v" } } })
    local before = lines()
    press("gl")
    assert.same({}, notes)
    assert.equals(before[1], lines()[1])
    assert.matches("2 rows", lines()[1], 1, true)
    vim.fn.delete(path)
  end)

  it("keeps a window toggle across agent updates and reports it", function()
    local id = open(growth())
    press("gl")
    local result = chartifier.show_chart({ chart_id = id, update = "append_points", labels = { "d" },
      series = { { values = { 5000 } } } }, CTX)
    assert.matches("; y axis log10 %(set in the chart window%)$", result)
    assert.matches("70.71", text(), 1, true)
  end)

  it("falls back to linear when an update brings values the log axis cannot show", function()
    local id = open(growth())
    press("gl")
    local result = chartifier.show_chart({ chart_id = id, update = "append_points", labels = { "d" },
      series = { { values = { -4 } } } }, CTX)
    assert.matches("; y axis back to linear: series%[1%]%.values%[4%] must be positive for yscale=log10$", result)
    result = chartifier.show_chart({ chart_id = id, update = "append_points", labels = { "e" },
      series = { { values = { 7 } } } }, CTX)
    assert.is_nil(result:find("axis", 1, true))
  end)

  it("keeps the axis whose window scale still works when both axes were switched", function()
    local id = open({ kind = "scatter", width = 60, series = { { x = { 1, 10, 100 }, values = { 1, 10, 1000 } } } })
    press("gl")
    press("gL")
    local result = chartifier.show_chart({ chart_id = id, update = "append_points",
      series = { { x = { 1000 }, values = { -5 } } } }, CTX)
    assert.matches("; x axis log10 %(set in the chart window%); y axis back to linear: series%[1%]%.values%[4%] must be"
      .. " positive for yscale=log10$", result)
    result = chartifier.show_chart({ chart_id = id, update = "append_points",
      series = { { x = { 2000 }, values = { 3 } } } }, CTX)
    assert.matches("; x axis log10 %(set in the chart window%)$", result)
  end)

  it("refuses an update that fails with and without the toggle, keeping the toggle", function()
    local id = open(growth({ kind = "scatter", labels = nil, trend = { fit = "exponential" },
      series = { { x = { 1, 2, 3 }, values = { 1, 10, 1000 } } } }))
    press("gl")
    local result = chartifier.show_chart({ chart_id = id, update = "append_points",
      series = { { x = { 4 }, values = { -1 } } } }, CTX)
    assert.equals("show_chart: series[1].values[4] must be positive for a exponential trend", result)
    result = chartifier.show_chart({ chart_id = id, update = "append_points",
      series = { { x = { 4 }, values = { 2000 } } } }, CTX)
    assert.matches("y axis log10 %(set in the chart window%)", result)
  end)
end)

describe("computed values in tool results", function()
  before_each(function() CTX = { bufnr = api.nvim_create_buf(false, true) } end)
  after_each(function()
    local win = chart_win()
    if win then api.nvim_win_close(win, true) end
    api.nvim_buf_delete(CTX.bufnr, { force = true })
  end)

  it("appends trend and stats reports to the confirmation", function()
    local _, result = open({ kind = "scatter", series = { { name = "p", x = { 1, 2, 3 }, values = { 5, 8, 11 } } },
      trend = { fit = "linear" }, stats = true })
    assert.matches("; trend p: linear y = 2 %+ 3·x, R² = 1; stats p: n=3 min=5 max=11 mean=8 ", result)
  end)

  it("recomputes an index transform over appended points from the original first value", function()
    local id = open({ kind = "line", labels = { "a", "b" }, transform = "index", series = { { values = { 4, 8 } } } })
    chartifier.show_chart({ chart_id = id, update = "append_points", labels = { "c" }, series = { { values = { 2 } } } }, CTX)
    assert.matches("200", text(), 1, true)
    assert.matches(" 50│", text(), 1, true)
  end)

  it("appends before and after batches to a compare chart and recomputes the report", function()
    local id = open({ kind = "diverging", labels = { "a" }, compare = "difference",
      series = { { name = "before", values = { 1 } }, { name = "after", values = { 2 } } } })
    local result = chartifier.show_chart({ chart_id = id, update = "append_points", labels = { "b" },
      series = { { values = { 10 } }, { values = { 4 } } } }, CTX)
    assert.matches("; compare difference: largest %+1 %(a%), smallest %-6 %(b%)$", result)
  end)

  it("recomputes trend, stats and stat references after append_points", function()
    local id = open({ kind = "line", labels = { "a", "b" }, trend = { fit = "linear" }, stats = true,
      references = { { axis = "y", stat = "mean" } }, series = { { name = "s", values = { 1, 3 } } } })
    local result = chartifier.show_chart({ chart_id = id, update = "append_points", labels = { "c" },
      series = { { values = { 8 } } } }, CTX)
    assert.matches("reference y mean of s = 4", result, 1, true)
    assert.matches("trend s: linear y = %-3 %+ 3%.5·x, R² = 0%.942308", result)
    assert.matches("stats s: n=3 min=1 max=8 mean=4 ", result, 1, true)
  end)

  it("names the compare rule when add_series breaks it", function()
    local id = open({ kind = "diverging", labels = { "a" }, compare = "difference",
      series = { { name = "before", values = { 1 } }, { name = "after", values = { 2 } } } })
    local result = chartifier.show_chart({ chart_id = id, update = "add_series", series = { { values = { 3 } } } }, CTX)
    assert.equals("show_chart: compare needs exactly two series: before, then after", result)
  end)
end)
