-- Run: busted tests/tool_spec.lua

local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")

local straps = require("straps").setup({})
straps.config.session_dir = vim.fn.tempname()
local registry = require("straps.registry")

vim.g.loaded_straps = nil
vim.cmd("source " .. vim.fn.fnameescape(H.straps_root .. "/plugin/straps.lua"))
vim.g.loaded_straps_chartifier = nil
vim.cmd("source " .. vim.fn.fnameescape(H.root .. "/plugin/straps_chartifier.lua"))
local chartifier = require("straps_chartifier")

local INPUT = {
  kind = "bar", title = "Hits", unit = "ms", labels = { "a", "b" },
  series = { { name = "x", values = { 3, 1 } } },
}

local function chart_wins()
  local out = {}
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    local b = vim.api.nvim_win_get_buf(w)
    if vim.bo[b].filetype == "strapschart" then out[#out + 1] = w end
  end
  return out
end

local function close_charts()
  for _, w in ipairs(chart_wins()) do vim.api.nvim_win_close(w, true) end
end

describe("registration from the plugin file", function()
  it("defines the tool, the renderer fn, the skill and the prompt layer", function()
    assert.is_not_nil(registry.get("tool.show_chart"))
    assert.is_not_nil(registry.get("fn.chartifier_render"))
    assert.is_not_nil(registry.get("skill.charting"))
    assert.is_not_nil(registry.get("fn.system_prompt_layer.chartifier"))
    assert.equals("registered", chartifier.status().prompt_layer)
    assert.is_true(chartifier.status().tool)
  end)

  it("is guarded against a second source", function()
    assert.is_true(vim.g.loaded_straps_chartifier)
    local v = registry.get("tool.show_chart").version
    vim.cmd("source " .. vim.fn.fnameescape(H.root .. "/plugin/straps_chartifier.lua"))
    assert.equals(v, registry.get("tool.show_chart").version)
  end)
end)

describe("permissions", function()
  it("classifies show_chart as read so hook.confirm auto-allows it", function()
    assert.equals("read", registry.call("fn.capability", "show_chart", INPUT))
    assert.is_true(registry.call("fn.readonly_policy", "show_chart", INPUT))
    assert.is_true(registry.call("hook.confirm", "show_chart", INPUT, {}))
    assert.equals("agent_tool", registry.call("fn.capability", "show_chart_missing", INPUT))
  end)
end)

describe("tool.show_chart", function()
  after_each(close_charts)

  it("opens a chart split and reports kind, title, counts and lines", function()
    local before = #chart_wins()
    local result = registry.call("tool.show_chart", INPUT)
    assert.matches("^opened a bar chart — Hits %(2 labels, 1 series, 3 lines%); chart_id=%d+$", result)
    assert.equals(before + 1, #chart_wins())
    local b = vim.api.nvim_win_get_buf(chart_wins()[1])
    local lines = vim.api.nvim_buf_get_lines(b, 0, -1, false)
    assert.equals("Hits", lines[1])
    assert.matches("^a │" .. ("█"):rep(10) .. ".* 3 ms$", lines[2])
    assert.equals("Hits %=g? keys", vim.wo[chart_wins()[1]].winbar)
  end)

  it("reports histogram bins and omits the title segment when there is none", function()
    local result = registry.call("tool.show_chart",
      { kind = "histogram", bins = 3, series = { { values = { 1, 2, 3 } } } })
    assert.matches("^opened a histogram chart %(3 bins, 1 series, 3 lines%); chart_id=%d+$", result)
  end)

  it("reports scatter points across series", function()
    local result = registry.call("tool.show_chart", { kind = "scatter", height = 2,
      series = { { x = { 1, 2 }, values = { 1, 2 } }, { x = { 3 }, values = { 3 } } } })
    assert.matches("^opened a scatter chart %(3 points, 2 series, 5 lines%); chart_id=%d+$", result)
  end)

  it("returns an error string for bad input and opens nothing", function()
    local before = #chart_wins()
    assert.equals("show_chart: kind must be one of bar, stacked, diverging, column, stacked_column, line, scatter,"
      .. " sparkline, histogram, stairs, boxplot, heatmap, timeline (got pie)",
      registry.call("tool.show_chart", { kind = "pie", labels = { "a" }, series = { { values = { 1 } } } }))
    assert.equals("show_chart: series[1] has 1 values but there are 2 labels",
      registry.call("tool.show_chart", { kind = "bar", labels = { "a", "b" }, series = { { values = { 1 } } } }))
    assert.equals("show_chart: input must be an object", registry.call("tool.show_chart", nil))
    assert.equals(before, #chart_wins())
  end)

  it("returns the renderer's refusal as an error string", function()
    local labels, values = {}, {}
    for i = 1, 30 do
      labels[i] = "label" .. i
      values[i] = i
    end
    local result = registry.call("tool.show_chart",
      { kind = "column", width = 20, labels = labels, series = { { values = values } } })
    assert.equals("show_chart: 30 labels x 1 series do not fit in width 20; raise width or reduce the data", result)
    assert.equals(0, #chart_wins())
  end)

  it("honors config.split, config.highlight and the split override", function()
    chartifier.config.split = "horizontal"
    chartifier.config.highlight = false
    registry.call("tool.show_chart", INPUT)
    local w = chart_wins()[1]
    local layout = vim.fn.winlayout()
    assert.equals(w, layout[2][#layout[2]][2])
    local ns = vim.api.nvim_create_namespace("straps_chartifier")
    assert.equals(0, #vim.api.nvim_buf_get_extmarks(vim.api.nvim_win_get_buf(w), ns, 0, -1, {}))
    close_charts()
    chartifier.config.highlight = true
    registry.call("tool.show_chart", vim.tbl_extend("force", INPUT, { split = "vertical" }))
    w = chart_wins()[1]
    assert.equals("row", vim.fn.winlayout()[1])
    assert.equals(3, #vim.api.nvim_buf_get_extmarks(vim.api.nvim_win_get_buf(w), ns, 0, -1, {}))
    chartifier.config.split = "vertical"
  end)

  it("draws through fn.chartifier_render so a redefinition changes the output", function()
    registry.define({
      name = "fn.chartifier_render",
      kind = "fn",
      source = [[return function(spec) return { lines = { "custom " .. spec.kind }, spans = {} } end]],
    }, { scope = "global" })
    local result = registry.call("tool.show_chart", INPUT)
    assert.matches("^opened a bar chart — Hits %(2 labels, 1 series, 1 lines%); chart_id=%d+$", result)
    local b = vim.api.nvim_win_get_buf(chart_wins()[1])
    assert.same({ "custom bar" }, vim.api.nvim_buf_get_lines(b, 0, -1, false))
    registry.define({
      name = "fn.chartifier_render",
      kind = "fn",
      source = [[return function(spec) error("renderer broke") end]],
    }, { scope = "global" })
    close_charts()
    assert.matches("^show_chart: .*renderer broke", registry.call("tool.show_chart", INPUT))
    assert.equals(0, #chart_wins())
    registry.define({
      name = "fn.chartifier_render",
      kind = "fn",
      source = [[return function(spec) return require("straps_chartifier.render").render(spec) end]],
    }, { scope = "global" })
  end)
end)

describe("chart data and updates", function()
  after_each(close_charts)

  it("uses live buffer data and leaves the chart alone when a source is malformed", function()
    local data = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(data, 0, -1, false, { "irrelevant", "step,ms", "parse,7.25" })
    local input = { kind = "bar", source = { format = "csv", bufnr = data, start_line = 2, end_line = 3,
      label = "step", values = { "ms" } } }
    assert.matches("buffer " .. data .. ":2%-3 %(1 rows%)", chartifier.show_chart(input))
    local win = chart_wins()[1]
    local buf = vim.api.nvim_win_get_buf(win)
    local before = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    assert.matches("7%.25$", before[2])
    vim.api.nvim_buf_set_lines(data, 2, 3, false, { "parse,bad" })
    assert.matches("^show_chart: .*finite number", chartifier.show_chart(input))
    assert.equals(buf, vim.api.nvim_win_get_buf(win))
    assert.same(before, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    vim.api.nvim_buf_delete(data, { force = true })
  end)

  it("updates a hidden chart in its owner session and refuses invalid batches without changing it", function()
    local owner, other = vim.api.nvim_create_buf(false, true), vim.api.nvim_create_buf(false, true)
    local ctx = { bufnr = owner }
    local id = chartifier.show_chart(INPUT, ctx):match("chart_id=(%d+)")
    local win = chart_wins()[1]
    local original = vim.api.nvim_win_get_buf(win)
    chartifier.show_chart(INPUT, ctx)
    local visible = vim.api.nvim_win_get_buf(win)
    local request = { chart_id = id, update = "add_series", series = { { name = "y", values = { 9, 4 } } } }
    assert.matches("unknown chart_id", chartifier.show_chart(request, { bufnr = other }))
    assert.matches("unknown chart_id", chartifier.show_chart(request))
    assert.matches("^updated a bar chart", chartifier.show_chart(request, ctx))
    assert.equals(visible, vim.api.nvim_win_get_buf(win))
    local before = vim.api.nvim_buf_get_lines(original, 0, -1, false)
    assert.matches(" 9 ms", table.concat(before, "\n"))
    request = { chart_id = id, update = "append_points", labels = { "c" }, series = { { values = { 8 } } } }
    assert.matches("one batch per existing series", chartifier.show_chart(request, ctx))
    assert.same(before, vim.api.nvim_buf_get_lines(original, 0, -1, false))
    request.series[2] = { values = { 2 } }
    assert.matches("3 labels, 2 series", chartifier.show_chart(request, ctx))
    vim.api.nvim_buf_delete(owner, { force = true })
    assert.matches("unknown chart_id", chartifier.show_chart(request, { bufnr = other }))
    vim.api.nvim_buf_delete(other, { force = true })
  end)

  it("draws separate metric units and the same label order in small multiples", function()
    local render = require("straps_chartifier.render")
    local spec = assert(render.normalize({ kind = "bar", title = "Build", small_multiples = true, sort = "desc",
      labels = { "α", "β" }, series = { { name = "Time", values = { 1, 2 }, unit = "ms" },
        { name = "Size", values = { 99, 4 }, unit = "KB" } } }))
    local drawn = assert(render.render(spec))
    assert.same({ "Build", "Time", "Size" }, { drawn.lines[1], drawn.lines[3], drawn.lines[7] })
    assert.matches("^β .*2 ms$", drawn.lines[4])
    assert.matches("^β .*4 KB$", drawn.lines[8])
    assert.equals(7, drawn.regions[3].row)
    assert.equals("β", drawn.regions[3].label)
  end)
end)

describe("chart window", function()
  after_each(close_charts)

  it("defaults width to the chart window's text width when it is narrower than max_width", function()
    local result = registry.call("tool.show_chart", { kind = "bar", labels = { "a", "b" },
      series = { { values = { 3, 1 } } } })
    assert.is_nil(result:find("clamped", 1, true))
    local w = chart_wins()[1]
    local info = vim.fn.getwininfo(w)[1]
    local textw = info.width - info.textoff
    assert.is_true(textw < chartifier.config.max_width)
    local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(w), 0, -1, false)
    assert.equals(textw, vim.fn.strdisplaywidth(lines[1]))
  end)

  it("appends clamp notes to the result", function()
    local result = registry.call("tool.show_chart", vim.tbl_extend("force", INPUT, { width = 500, height = 0 }))
    assert.matches("; width clamped to 100; height clamped to 1$", result)
    result = registry.call("tool.show_chart", vim.tbl_extend("force", INPUT, { width = 30, height = 4 }))
    assert.is_nil(result:find("clamped", 1, true))
  end)

  it("reuses the window already showing a chart", function()
    registry.call("tool.show_chart", INPUT)
    local first = chart_wins()[1]
    local first_buf = vim.api.nvim_win_get_buf(first)
    local wins = #vim.api.nvim_list_wins()
    registry.call("tool.show_chart", vim.tbl_extend("force", INPUT, { title = "Second" }))
    assert.same({ first }, chart_wins())
    assert.equals(wins, #vim.api.nvim_list_wins())
    assert.equals("Second", vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(first), 0, 1, false)[1])
    assert.is_true(vim.bo[first_buf].buflisted)
  end)

  it("escapes % in the winbar title", function()
    registry.call("tool.show_chart", vim.tbl_extend("force", INPUT, { title = "50% done" }))
    assert.equals("50%% done %=g? keys", vim.wo[chart_wins()[1]].winbar)
  end)

  it("keeps names independent of titles", function()
    registry.call("tool.show_chart", INPUT)
    local first = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(chart_wins()[1]))
    registry.call("tool.show_chart", INPUT)
    local second = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(chart_wins()[1]))
    assert.not_equals(first, second)
    assert.is_nil(second:find("Hits", 1, true))
  end)
end)

describe("status and setup", function()
  it("reports the layer disabled when prompt_layer is false even after registration", function()
    assert.equals("registered", chartifier.status().prompt_layer)
    chartifier.config.prompt_layer = false
    assert.equals("disabled by config.prompt_layer", chartifier.status().prompt_layer)
    chartifier.config.prompt_layer = true
  end)

  it("puts the configured defaults into the width and height descriptions", function()
    local props = registry.get("tool.show_chart").input_schema.properties
    assert.matches("at most 100%)", props.width.description)
    assert.matches("%(default 8%)", props.height.description)
    chartifier.setup({ max_width = 90, height = 12 })
    props = registry.get("tool.show_chart").input_schema.properties
    assert.matches("20 to 90 ", props.width.description)
    assert.matches("%(default 12%)", props.height.description)
    chartifier.setup({ max_width = 100, height = 8 })
  end)

  it("names exactly the kinds whose output depends on height in the height description", function()
    local render = require("straps_chartifier.render")
    local schema = registry.get("tool.show_chart").input_schema.properties
    local function lines_for(kind, height)
      local input = { kind = kind, labels = { "a", "b" }, series = { { values = { 1, 2 } } }, height = height }
      if kind == "histogram" or kind == "boxplot" then input.labels = nil end
      if kind == "timeline" then input.labels, input.series, input.spans = nil, nil, { { label = "a", start = 0, finish = 1 } } end
      if kind == "scatter" then input.labels, input.series = nil, { { x = { 1, 2 }, values = { 1, 2 } } } end
      return #render.render(assert(render.normalize(input, chartifier.config))).lines
    end
    local uses, described = {}, {}
    for _, kind in ipairs(schema.kind.enum) do
      if lines_for(kind, 2) ~= lines_for(kind, 5) then uses[#uses + 1] = kind end
      if schema.height.description:find("[ ,]" .. kind .. "[ ,]") then described[#described + 1] = kind end
    end
    assert.same({ "column", "stacked_column", "line", "scatter", "stairs" }, uses)
    assert.same(uses, described)
    local entry, inside = {}, false
    for _, line in ipairs(vim.fn.readfile(H.root .. "/doc/straps-chartifier.txt")) do
      if inside and line:find("%*[^%s%*|]+%*") then break end
      if inside then entry[#entry + 1] = line end
      if line:find("*straps-chartifier-height*", 1, true) then inside = true end
    end
    assert.is_true(#entry > 0, "doc/straps-chartifier.txt has no *straps-chartifier-height* entry")
    local text = table.concat(entry, "\n")
    for _, kind in ipairs(schema.kind.enum) do
      assert.equals(vim.tbl_contains(uses, kind), text:find("%f[%w_]" .. kind .. "%f[^%w_]") ~= nil, kind)
    end
  end)
end)

describe("tool schema", function()
  it("reaches the API tool list with the nested series schema intact", function()
    local tools = registry.call("fn.build_tools")
    local found
    for _, t in ipairs(tools) do
      if t.name == "show_chart" then found = t end
    end
    assert.is_not_nil(found)
    assert.is_nil(found.input_schema.required)
    assert.same({ "format" }, found.input_schema.properties.source.required)
    assert.same({ "axis" }, found.input_schema.properties.references.items.required)
    assert.same({ "fit" }, found.input_schema.properties.trend.required)
    assert.is_false(found.input_schema.properties.trend.additionalProperties)
    assert.is_not_nil(found.input_schema.properties.source.properties.group_by)
    assert.equals("object", found.input_schema.properties.series.items.type)
    assert.same({ "values" }, found.input_schema.properties.series.items.required)
  end)
end)
