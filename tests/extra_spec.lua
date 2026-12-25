dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")

local extra = require("straps_chartifier.extra")
local render = require("straps_chartifier.render")
local helpers = {
  with_unit = render.with_unit,
  format_number = render.format_number,
  exact_number = render.exact_number,
  series_group = render.series_group,
  dwidth = vim.fn.strdisplaywidth,
  fit_labels = render.fit_labels,
  significant_digits = render.significant_digits,
  pad_right = function(s, n) return s .. string.rep(" ", n - vim.fn.strdisplaywidth(s)) end,
  pad_left = function(s, n) return string.rep(" ", n - vim.fn.strdisplaywidth(s)) .. s end,
  add_line = function(out, line, spans)
    out.lines[#out.lines + 1] = line
    for _, s in ipairs(spans or {}) do
      out.spans[#out.spans + 1] = { row = #out.lines - 1, col_start = s[1], col_end = s[2], group = s[3] }
    end
  end,
}

local function normalize(input, config)
  local spec = { kind = input.kind, series = vim.deepcopy(input.series or {}), width = 24, unit = input.unit }
  return extra.normalize(spec, input, config or { max_bars = 60 })
end

local function draw(input)
  local spec, err = normalize(input)
  assert(spec, err)
  return extra.render({ lines = {}, spans = {}, regions = {} }, spec, helpers)
end

describe("extra charts", function()
  it("validates shapes, limits and sort", function()
    local _, err = normalize({ kind = "boxplot", series = { { name = "x", values = {} } } })
    assert.matches("non%-empty", err)
    _, err = normalize({ kind = "heatmap", labels = { "a", "b" }, series = { { name = "x", values = { 1 } } } })
    assert.matches("must have 2 values", err)
    _, err = normalize({ kind = "timeline", spans = { { label = "x", start = -1, finish = 2 } } })
    assert.matches("0 <= start <= finish", err)
    _, err = normalize({ kind = "timeline", spans = { { label = "x", start = 2, finish = 1 } } })
    assert.matches("0 <= start <= finish", err)
    _, err = normalize({ kind = "timeline", spans = { { label = "x", start = 0, finish = math.huge } } })
    assert.matches("finite", err)
    _, err = normalize({ kind = "boxplot", sort = "asc", series = { { name = "x", values = { 1 } } } })
    assert.matches("does not support sort", err)
    _, err = normalize({ kind = "heatmap", labels = { "a", "b" }, series = { { name = "x", values = { 1, 2 } } } }, { max_bars = 1 })
    assert.matches("exceed max_bars=1", err)
  end)

  for name, separator in pairs({ newline = "\n", carriage_return = "\r", nul = "\0" }) do
    it("rejects " .. name .. " in a heatmap row label", function()
      local spec, err = render.normalize({ kind = "heatmap", labels = { "", "a" .. separator .. "b" },
        series = { { name = "x", values = { 1, 2 } } } })
      assert.is_nil(spec)
      assert.equals("labels[2] must be single-line text", err)
    end)

    it("rejects " .. name .. " in a timeline span label", function()
      local spec, err = render.normalize({ kind = "timeline", spans = {
        { label = "", start = 0, finish = 1 }, { label = "a" .. separator .. "b", start = 1, finish = 2 },
      } })
      assert.is_nil(spec)
      assert.equals("spans[2].label must be single-line text", err)
    end)
  end

  it("plots interpolated quartiles and outliers while retaining each sample", function()
    local out = draw({ kind = "boxplot", series = { { name = "α", values = { 0, 1, 2, 3, 100 } } } })
    assert.matches("┃", out.lines[1])
    assert.matches("•", out.lines[1])
    assert.equals(5, #out.regions)
    assert.equals("100", out.regions[5].text)
    local r = out.regions[5]
    assert.equals("•", out.lines[r.row + 1]:sub(r.col_start + 1, r.col_end))
    assert.equals("α", r.label)
  end)

  it("shows equal samples and a single sample", function()
    local out = draw({ kind = "boxplot", series = { { name = "x", values = { 5, 5 } }, { name = "y", values = { 5 } } } })
    assert.matches("┃", out.lines[1])
    assert.matches("┃", out.lines[2])
    assert.equals(3, #out.regions)
  end)

  it("keeps the median glyph and both sample regions when an outlier shares its cell", function()
    local spec = assert(render.normalize({ kind = "boxplot", width = 20,
      series = { { name = "long series name", values = { 0, 1, 2, 2, 2, 3, 20, 1000 } } } }))
    local out = render.render(spec)
    local median, outlier = out.regions[3], out.regions[7]
    assert.equals("┃", out.lines[median.row + 1]:sub(median.col_start + 1, median.col_end))
    assert.same({ median.row, median.col_start, median.col_end }, { outlier.row, outlier.col_start, outlier.col_end })
    local texts = {}
    for i, r in ipairs(out.regions) do texts[i] = r.text:match("^long series name: (.+)$") end
    assert.same({ "0", "1", "2", "2", "2", "3", "20", "1000" }, texts)
  end)

  it("cuts long labels at the start to 40% of the width and keeps the whole label in the regions", function()
    local path = "lua/straps_chartifier/cartesian.lua"
    local heatmap = render.render(assert(render.normalize({ kind = "heatmap", width = 40, labels = { path },
      series = { { name = "n", values = { 1 } } } })))
    assert.equals("…r/cartesian.lua  1", heatmap.lines[2])
    assert.equals(path, heatmap.regions[1].label)
    assert.equals(path .. ": 1", heatmap.regions[1].text)
    local timeline = render.render(assert(render.normalize({ kind = "timeline", width = 40, unit = "s",
      spans = { { label = path, start = 0, finish = 0.004 } } })))
    assert.matches("^…r/cartesian%.lua │━", timeline.lines[1])
    assert.equals(path, timeline.regions[1].label)
    assert.equals(path .. ": 0 – 0.004", timeline.regions[1].text)
    assert.matches("0 s – 0%.004 s$", timeline.lines[2])
    local boxplot = render.render(assert(render.normalize({ kind = "boxplot", width = 40, unit = "s",
      series = { { name = path, values = { 1.0041, 1.0049 } } } })))
    assert.matches("^…r/cartesian%.lua │", boxplot.lines[1])
    assert.equals(path, boxplot.regions[1].label)
    assert.equals(path .. ": 1.0041", boxplot.regions[1].text)
    assert.matches("1%.004 s – 1%.005 s$", boxplot.lines[2])
  end)

  it("shows rectangular heatmap values and byte regions", function()
    local out = draw({ kind = "heatmap", labels = { "α", "b" }, series = {
      { name = "first", values = { -1.25, 3 } }, { name = "second", values = { 2, 4 } },
    } })
    assert.equals(4, #out.regions)
    local r = out.regions[1]
    assert.equals("-1.25", r.text)
    assert.equals("α", r.label)
    assert.equals("-1.25", out.lines[r.row + 1]:sub(r.col_start + 1, r.col_end))
    assert.equals("4", out.regions[4].text)
    assert.equals("StrapsChartHeat1", out.spans[1].group)
    assert.equals("StrapsChartHeat8", out.spans[4].group)
  end)

  it("displays a small nonzero heatmap value with its unit", function()
    local spec = assert(render.normalize({ kind = "heatmap", labels = { "界" }, unit = "ms",
      series = { { name = "x", values = { 1e-8 } } } }))
    local out = render.render(spec)
    local r = out.regions[1]
    local text = out.lines[r.row + 1]:sub(r.col_start + 1, r.col_end)
    assert.equals(1e-8, tonumber(text:match("^(.*) ms$")))
    assert.equals(text, r.text)
  end)

  it("aligns heatmap columns to the displayed widths of large values with units", function()
    local spec = assert(render.normalize({ kind = "heatmap", labels = { "界", "" }, unit = "%",
      series = { { name = "X", values = { 1e20, 2 } }, { name = "Y", values = { 3, 4 } } } }))
    local out = render.render(spec)
    local header = out.lines[1]
    local first_end = vim.fn.strdisplaywidth(header:sub(1, assert(header:find("X", 1, true))))
    local expected_values = { 1e20, 3, 2, 4 }
    for i, r in ipairs(out.regions) do
      local line = out.lines[r.row + 1]
      assert.equals(i % 2 == 1 and first_end or vim.fn.strdisplaywidth(header), vim.fn.strdisplaywidth(line:sub(1, r.col_end)))
      local text = line:sub(r.col_start + 1, r.col_end)
      assert.equals(expected_values[i], tonumber(text:match("^(.*)%%$")))
      assert.equals(text, r.text)
      assert.equals(i <= 2 and "界" or "", r.label)
      local span = out.spans[i]
      assert.same({ r.row, r.col_start, r.col_end }, { span.row, span.col_start, span.col_end })
    end
    assert.equals(4, #out.regions)
  end)

  it("renders each timeline span and preserves zero duration", function()
    local out = draw({ kind = "timeline", spans = {
      { label = "α", start = 0, finish = 2 }, { label = "", start = 2, finish = 2 },
    } })
    assert.equals(2, #out.regions)
    assert.equals("0 – 2", out.regions[1].text)
    local r = out.regions[2]
    assert.equals("━", out.lines[r.row + 1]:sub(r.col_start + 1, r.col_end))
    assert.equals("", r.label)
  end)
end)
