dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")

local render = require("straps_chartifier.render")

local CONFIG = { max_width = 80, height = 8, max_bars = 60 }

local function spec(input)
  local s, err = render.normalize(input, CONFIG)
  assert(s, err)
  return s
end

local function refused(input, message)
  local s, err = render.normalize(input, CONFIG)
  assert.is_nil(s)
  assert.equals(message, err)
end

local function plot(input)
  local s = spec(input)
  return render.render(s), s
end

local function scatter(fit, extra)
  return vim.tbl_extend("force", { kind = "scatter", style = "ascii", width = 40, height = 9,
    series = { { name = "pts", x = { 0, 10 }, values = { 0, 10 } } }, trend = { fit = fit } }, extra or {})
end

local function plot_rows(out)
  local rows = {}
  for _, l in ipairs(out.lines) do
    local bar = l:find("|", 1, true)
    if bar then rows[#rows + 1] = l:sub(bar + 1) end
  end
  return rows
end

local function count(text, glyph)
  return select(2, text:gsub(glyph:gsub("%p", "%%%0"), ""))
end

describe("trend validation", function()
  it("refuses kinds and shapes it does not support", function()
    local bar = { kind = "bar", labels = { "a" }, series = { { values = { 1 } } }, trend = { fit = "linear" } }
    refused(bar, "trend is only supported for line and scatter")
    refused({ kind = "stairs", labels = { "a", "b" }, series = { { values = { 1, 2 } } }, trend = { fit = "linear" } },
      "trend is only supported for line and scatter")
    refused({ kind = "histogram", series = { { values = { 1, 2 } } }, trend = { fit = "linear" } },
      "trend is only supported for line and scatter")
    refused({ kind = "boxplot", series = { { values = { 1, 2 } } }, trend = { fit = "linear" } },
      "trend is only supported for line and scatter")
    refused(scatter("cubic"), "trend.fit must be linear, exponential, power, logarithmic or moving_average")
    refused(scatter("linear", { trend = { fit = "linear", window = 3 } }), "trend.window is only used by moving_average")
    refused(scatter("linear", { trend = { fit = "linear", color = "red" } }), "trend accepts only fit and window")
    refused(scatter("moving_average", { trend = { fit = "moving_average", window = 2 } }),
      "trend.fit=moving_average is only supported for line")
  end)

  it("refuses data the fit cannot use", function()
    refused(scatter("exponential"), "series[1].values[1] must be positive for a exponential trend")
    refused(scatter("logarithmic"), "series[1].x[1] must be positive for a logarithmic trend")
    refused(scatter("power", { series = { { x = { 1, 2 }, values = { 1, -1 } } } }),
      "series[1].values[2] must be positive for a power trend")
    refused(scatter("power", { series = { { x = { 0, 2 }, values = { 1, 2 } } } }), "series[1].x[1] must be positive for a power trend")
    refused(scatter("linear", { series = { { x = { -1e308, 1e308 }, values = { 1, 2 } } } }),
      "series[1] has no finite linear fit")
    refused({ kind = "line", labels = { "a", "b", "c" }, series = { { values = { 1, 2, 3 } } },
      trend = { fit = "moving_average", window = 2.5 } }, "trend.window must be an integer from 2 to 2 for series[1]")
    refused(scatter("linear", { series = { { x = { 2, 2 }, values = { 1, 3 } } } }),
      "series[1] needs at least two distinct x values for a trend")
    refused({ kind = "line", labels = { "a", "b", "c" }, series = { { values = { 1, 2, 3 } } },
      trend = { fit = "moving_average", window = 3 } }, "trend.window must be an integer from 2 to 2 for series[1]")
    refused({ kind = "line", labels = { "a", "b" }, sort = "desc", series = { { values = { 1, 2 } } },
      trend = { fit = "linear" } }, "trend cannot be combined with sort")
  end)
end)

describe("trend drawing", function()
  it("draws a dotted ascii trend through cells the data leaves empty", function()
    local out = plot(scatter("linear", { series = { { name = "pts", x = { 0, 5, 10 }, values = { 0, 6, 10 } } } }))
    local trend_cells = count(table.concat(plot_rows(out), "\n"), "~")
    assert.is_true(trend_cells >= 10 and trend_cells <= 25, trend_cells .. " trend cells, expected a dotted line")
    assert.equals("~ pts: linear y = 0.333333 + 1*x (R^2 0.986842)", out.lines[#out.lines])
  end)

  it("lets a reference line win over a trend-only cell", function()
    local input = scatter("linear", { series = { { name = "pts", x = { 0, 10 }, values = { 0, 10 } } },
      references = { { axis = "y", value = 5 } } })
    local rows = plot_rows(plot(input))
    local middle = rows[5]
    assert.equals(0, count(middle, "~"))
    assert.is_true(count(middle, "-") >= 30)
  end)

  it("puts the fit on the last trend cell's inspection region", function()
    for _, style in ipairs({ "ascii", "block", "braille" }) do
      for width = 20, 60 do
        local out = plot({ kind = "scatter", style = style, width = width, height = 7,
          series = { { name = "p", x = { 0, 1, 2, 3 }, values = { 1, 2, 2, 8 } } }, trend = { fit = "linear" } })
        local found
        for _, r in ipairs(out.regions) do
          if r.text:find("p trend: linear", 1, true) then found = r end
        end
        assert.is_not_nil(found, style .. " width " .. width)
        local cell = out.lines[found.row + 1]:sub(found.col_start + 1, found.col_end)
        assert.is_true(cell ~= " " and cell ~= "⠀", ("%s width %d: region on blank cell"):format(style, width))
      end
    end
  end)

  it("uses a legend glyph that matches each style", function()
    for style, glyph in pairs({ ascii = "~", block = "░", braille = "┄" }) do
      local out = plot(scatter("linear", { style = style }))
      assert.equals(glyph .. " pts: ", out.lines[#out.lines]:sub(1, #glyph + 6), style)
    end
  end)

  it("fits and labels each series of a multi-series chart", function()
    local out, s = plot({ kind = "scatter", style = "ascii", width = 40, trend = { fit = "linear" },
      series = { { name = "u", x = { 0, 1, 2 }, values = { 1, 3, 5 } }, { name = "v", x = { 0, 1, 2 }, values = { 4, 3, 2 } } } })
    assert.equals("trend u: linear y = 1 + 2·x, R² = 1; trend v: linear y = 4 − 1·x, R² = 1", table.concat(s.report, "; "))
    assert.equals("~ u: linear y = 1 + 2*x (R^2 1)", out.lines[#out.lines - 2])
    assert.equals("~ v: linear y = 4 - 1*x (R^2 1)", out.lines[#out.lines - 1])
  end)

  it("keeps another series trend dots out of a data cell in braille", function()
    local base = { kind = "scatter", width = 30, height = 6, xlim = { 0, 10 }, ylim = { 0, 10 },
      series = { { name = "a", x = { 5, 5.0001 }, values = { 5, 5 } }, { name = "b", x = { 0, 10 }, values = { 0, 10 } } } }
    local plain = render.render(spec(base))
    local with = render.render(spec(vim.tbl_extend("force", base, { trend = { fit = "linear" } })))
    local function glyph(out)
      for _, r in ipairs(out.regions) do
        if r.text:find("^a: ") then return out.lines[r.row + 1]:sub(r.col_start + 1, r.col_end) end
      end
    end
    assert.equals(glyph(plain), glyph(with))
  end)

  it("draws a power fit as a straight line on log10 axes", function()
    local out = plot({ kind = "scatter", style = "ascii", width = 40, height = 9, xscale = "log10", yscale = "log10",
      series = { { name = "p", x = { 1, 100 }, values = { 1, 10000 } } }, trend = { fit = "power" } })
    local rows = plot_rows(out)
    local first = {}
    for r, row in ipairs(rows) do
      local c = row:find("[~*o]")
      if c then first[#first + 1] = { r, c } end
    end
    assert.is_true(#first >= 8)
    for i = 2, #first do assert.is_true(first[i][2] < first[i - 1][2], "row " .. first[i][1] .. " not left of previous") end
    local span = first[1][2] - first[#first][2]
    local step = span / (#first - 1)
    for i, cell in ipairs(first) do
      local expected = first[1][2] - (i - 1) * step
      assert.is_true(math.abs(cell[2] - expected) <= 2, ("row %d at col %d, expected about %d"):format(cell[1], cell[2], expected))
    end
  end)

  it("draws a moving average and reports its last value", function()
    local out, s = plot({ kind = "line", style = "ascii", width = 40, labels = { "a", "b", "c", "d" },
      series = { { name = "m", values = { 1, 3, 5, 7 } } }, trend = { fit = "moving_average", window = 2 } })
    assert.equals("trend m: moving average window 2, last 6", table.concat(s.report, "; "))
    assert.equals("~ m: moving average, window 2", out.lines[#out.lines])
    local last
    for _, r in ipairs(out.regions) do
      if r.text:find("m trend:", 1, true) then last = r end
    end
    assert.is_true(last.col_start >= #out.lines[last.row + 1] - 2, "trend stops at byte " .. last.col_start)
  end)

  it("reports exponential growth and doubling time with the x unit", function()
    local s = spec({ kind = "scatter", x_unit = "day", series = { { name = "g", x = { 0, 1, 2 }, values = { 3, 6, 12 } } },
      trend = { fit = "exponential" } })
    assert.equals("trend g: exponential y = 3·e^(0.693147·x), R² = 1, growth 100% per 1 day, doubling every 1 day",
      table.concat(s.report, "; "))
  end)

  it("reports halving time for decay", function()
    local s = spec({ kind = "scatter", series = { { name = "g", x = { 0, 1 }, values = { 8, 4 } } },
      trend = { fit = "exponential" } })
    assert.matches("growth %-50%% per 1 x, halving every 1 x$", table.concat(s.report, "; "))
  end)

  it("carries the fit into small-multiples panes", function()
    local out = plot({ kind = "line", style = "ascii", small_multiples = true, labels = { "a", "b", "c" },
      series = { { name = "u", values = { 1, 2, 3 } }, { name = "v", values = { 3, 2, 1 } } }, trend = { fit = "linear" } })
    local legends = 0
    for _, l in ipairs(out.lines) do
      if l:find("^~ [uv]: linear") then legends = legends + 1 end
    end
    assert.equals(2, legends)
  end)
end)
