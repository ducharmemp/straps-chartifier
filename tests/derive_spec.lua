dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")

local render = require("straps_chartifier.render")

local CONFIG = { max_width = 80, height = 8, max_bars = 60 }

local function normalize(input)
  return render.normalize(input, CONFIG)
end

local function spec(input)
  local s, err = normalize(input)
  assert(s, err)
  return s
end

local function refused(input, message)
  local s, err = normalize(input)
  assert.is_nil(s)
  assert.equals(message, err)
end

local function near_all(expected, actual)
  assert.equals(#expected, #actual)
  for i = 1, #expected do
    assert.is_true(math.abs(expected[i] - actual[i]) < 1e-4, ("index %d: %s vs %s"):format(i, expected[i], actual[i]))
  end
end

local function report(s)
  return table.concat(s.report, "; ")
end

local function line(transform, extra)
  return vim.tbl_extend("force", { kind = "line", labels = { "a", "b", "c" }, unit = "ms",
    series = { { name = "s", values = { 2, 4, 8 } } }, transform = transform }, extra or {})
end

describe("transform", function()
  it("computes cumulative sums", function()
    local s = spec(line("cumulative"))
    assert.same({ 2, 6, 14 }, s.series[1].values)
    assert.equals("ms", s.unit)
    assert.equals("transform cumulative", report(s))
  end)

  it("computes deltas and drops the first point and label", function()
    local s = spec(line("delta"))
    assert.same({ 2, 4 }, s.series[1].values)
    assert.same({ "b", "c" }, s.labels)
    assert.same({ "from 2 ms to 4 ms", "from 4 ms to 8 ms" }, s.series[1].original)
  end)

  it("drops the first x value for delta on numeric x", function()
    local s = spec({ kind = "line", series = { { x = { 1, 2, 4 }, values = { 2, 4, 8 } } }, transform = "delta" })
    assert.same({ 2, 4 }, s.series[1].x)
  end)

  it("indexes to the first value", function()
    local s = spec(line("index"))
    assert.same({ 100, 200, 400 }, s.series[1].values)
    assert.is_nil(s.unit)
  end)

  it("computes percent of series total", function()
    local s = spec(line("percent_of_total"))
    near_all({ 14.2857, 28.5714, 57.1429 }, s.series[1].values)
    assert.equals("%", s.unit)
    assert.same({ "2 ms", "4 ms", "8 ms" }, s.series[1].original)
  end)

  it("computes percent of label total across series", function()
    local s = spec({ kind = "stacked", labels = { "a", "b" }, transform = "percent_of_label",
      series = { { name = "x", values = { 1, 3 } }, { name = "y", values = { 3, 1 } } } })
    assert.same({ 25, 75 }, s.series[1].values)
    assert.same({ 75, 25 }, s.series[2].values)
  end)

  it("keeps originals aligned when sorting after a percent transform", function()
    local s = spec({ kind = "bar", labels = { "a", "b", "c" }, sort = "desc", transform = "percent_of_total",
      series = { { values = { 1, 3, 2 } } } })
    assert.same({ "b", "c", "a" }, s.labels)
    assert.same({ "3", "2", "1" }, s.series[1].original)
  end)

  it("refuses undefined or unsupported transforms", function()
    refused(line("index", { series = { { values = { 0, 1, 2 } } } }), "series[1].values[1] must be positive for transform index")
    refused(line("index", { series = { { values = { -2, 1, 2 } } } }), "series[1].values[1] must be positive for transform index")
    refused(line("percent_of_total", { series = { { values = { 0, 0, 0 } } } }),
      "series[1] sums to 0 or overflows, so percent_of_total is undefined")
    refused(line("delta", { labels = { "a" }, series = { { values = { 1 } } } }), "series[1] needs two or more points for delta")
    refused(line("percent_of_label"), "percent_of_label needs labels and two or more series")
    refused({ kind = "stacked", labels = { "a" }, transform = "percent_of_label",
      series = { { values = { 0 } }, { values = { 0 } } } }, "percent_of_label needs a nonzero finite total at label a")
    refused(line("median"), "transform must be cumulative, delta, index, percent_of_total or percent_of_label")
    refused(line("cumulative", { sort = "desc" }), "cumulative depends on input order and cannot be combined with sort")
    refused(line("delta", { sort = "asc" }), "delta depends on input order and cannot be combined with sort")
    refused(line("index", { sort = "desc" }), "index depends on input order and cannot be combined with sort")
    refused({ kind = "histogram", transform = "delta", series = { { values = { 1, 2 } } } },
      "transform is only supported for bar, stacked, diverging, column, stacked_column, line, stairs and sparkline")
    refused({ kind = "scatter", transform = "delta", series = { { x = { 1, 2 }, values = { 1, 2 } } } },
      "transform is only supported for bar, stacked, diverging, column, stacked_column, line, stairs and sparkline")
  end)

  it("keeps the bar kind's non-negative rule after a delta", function()
    local _, err = normalize({ kind = "bar", labels = { "a", "b" }, series = { { values = { 5, 2 } } }, transform = "delta" })
    assert.matches("bar charts take values >= 0", err, 1, true)
  end)

  it("shows the original value in inspection regions", function()
    local out = render.render(spec({ kind = "bar", labels = { "a", "b" }, unit = "ms",
      series = { { name = "s", values = { 1, 3 } } }, transform = "percent_of_total" }))
    assert.equals("a · s: 25% (1 ms)", out.regions[1].text)
  end)
end)

describe("compare", function()
  local function before_after(mode, kind)
    return { kind = kind or "diverging", labels = { "parse", "lex" }, compare = mode,
      series = { { name = "before", values = { 10, 20 } }, { name = "after", values = { 12, 15 } } } }
  end

  it("computes differences into one series", function()
    local s = spec(before_after("difference"))
    assert.equals(1, #s.series)
    assert.same({ 2, -5 }, s.series[1].values)
    assert.equals("after − before", s.series[1].name)
    assert.equals("compare difference: largest +2 (parse), smallest -5 (lex)", report(s))
    assert.equals("before 10, after 12", s.series[1].original[1])
  end)

  it("finds the largest change anywhere in the series", function()
    local s = spec({ kind = "diverging", labels = { "a", "b", "c" }, compare = "difference",
      series = { { name = "before", values = { 10, 20, 5 } }, { name = "after", values = { 12, 15, 9 } } } })
    assert.equals("compare difference: largest +4 (c), smallest -5 (b)", report(s))
  end)

  it("computes percent change", function()
    local s = spec(before_after("percent_change"))
    assert.same({ 20, -25 }, s.series[1].values)
    assert.equals("%", s.unit)
    assert.equals("compare percent_change: largest +20% (parse), smallest -25% (lex)", report(s))
  end)

  it("names numeric x positions in the report", function()
    local s = spec({ kind = "line", compare = "difference",
      series = { { x = { 1, 2 }, values = { 1, 5 } }, { x = { 1, 2 }, values = { 2, 3 } } } })
    assert.equals("compare difference: largest +1 (x = 1), smallest -2 (x = 2)", report(s))
  end)

  it("refuses invalid comparisons", function()
    local zero = before_after("percent_change")
    zero.series[1].values[2] = 0
    refused(zero, "percent_change needs a nonzero before value at lex")
    local three = before_after("difference")
    three.series[3] = { values = { 1, 2 } }
    refused(three, "compare needs exactly two series: before, then after")
    refused({ kind = "line", compare = "difference",
      series = { { x = { 1, 2 }, values = { 1, 5 } }, { x = { 1, 3 }, values = { 2, 3 } } } },
      "compare needs both series to share the same x values")
    refused(vim.tbl_extend("force", before_after("difference", "bar"), { small_multiples = true }),
      "compare cannot be combined with small_multiples")
    refused(vim.tbl_extend("force", before_after("difference"), { transform = "delta" }),
      "transform and compare cannot be combined")
    refused(before_after("ratio"), "compare must be difference or percent_change")
    refused({ kind = "scatter", compare = "difference", series = { { x = { 1 }, values = { 1 } }, { x = { 1 }, values = { 2 } } } },
      "compare is only supported for bar, stacked, diverging, column, stacked_column, line, stairs and sparkline")
  end)

  it("divides percent change by the magnitude of a negative before value and keeps units in originals", function()
    local s = spec({ kind = "diverging", labels = { "a" }, unit = "ms", compare = "percent_change",
      series = { { name = "before", values = { -10 } }, { name = "after", values = { -5 } } } })
    assert.same({ 50 }, s.series[1].values)
    assert.equals("before -10 ms, after -5 ms", s.series[1].original[1])
  end)
end)

describe("stats option", function()
  it("reports per-series statistics with the unit", function()
    local s = spec({ kind = "bar", labels = { "a", "b", "c", "d" }, unit = "ms", stats = true,
      series = { { name = "t", values = { 1, 2, 3, 4 } } } })
    assert.equals("stats t: n=4 min=1 max=4 mean=2.5 median=2.5 p90=3.7 p95=3.85 p99=3.97 sd=1.29099 sum=10 (ms)",
      report(s))
  end)

  it("describes histogram samples", function()
    local s = spec({ kind = "histogram", stats = true, series = { { name = "lat", values = { 1, 2, 3 } } } })
    assert.equals("stats lat: n=3 min=1 max=3 mean=2 median=2 p90=2.8 p95=2.9 p99=2.98 sd=1 sum=6", report(s))
  end)

  it("refuses timeline and non-boolean values", function()
    refused({ kind = "timeline", stats = true, spans = { { label = "a", start = 0, finish = 1 } } },
      "stats is not supported for timeline")
    refused({ kind = "bar", labels = { "a" }, stats = "yes", series = { { values = { 1 } } } }, "stats must be a boolean")
  end)

  it("always reports boxplot quartiles, whiskers and outliers", function()
    local s = spec({ kind = "boxplot", series = { { name = "g", values = { 1, 2, 3, 4, 100 } } } })
    assert.equals("box g: q1=2 median=3 q3=4 whiskers 1–4 outliers=1", report(s))
    s = spec({ kind = "boxplot", series = { { name = "h", values = { -100, 1, 2, 3, 4, 100 } } } })
    assert.equals("box h: q1=1.25 median=2.5 q3=3.75 whiskers 1–4 outliers=2", report(s))
  end)
end)

describe("numeric limits of derived values", function()
  it("refuses transforms and comparisons that overflow", function()
    refused({ kind = "bar", labels = { "a", "b" }, transform = "cumulative", series = { { values = { 1e308, 1e308 } } } },
      "transform cumulative produces a non-finite value at series[1] b")
    refused({ kind = "line", labels = { "a", "b" }, transform = "index", series = { { values = { 1e-300, 1e10 } } } },
      "transform index produces a non-finite value at series[1] b")
    refused({ kind = "diverging", labels = { "a" }, compare = "percent_change",
      series = { { values = { 1e-320 } }, { values = { 1e10 } } } }, "compare percent_change produces a non-finite value at series[1] a")
    refused({ kind = "bar", labels = { "a", "b" }, transform = "percent_of_total", series = { { values = { 1e308, 1e308 } } } },
      "series[1] sums to 0 or overflows, so percent_of_total is undefined")
    refused({ kind = "stacked", labels = { "a" }, transform = "percent_of_label",
      series = { { values = { 1e308 } }, { values = { 1e308 } } } }, "percent_of_label needs a nonzero finite total at label a")
  end)

  it("keeps original values at full precision", function()
    local s = spec({ kind = "bar", labels = { "a", "b" }, transform = "percent_of_total", series = { { values = { 1234567, 7654321 } } } })
    assert.same({ "1234567", "7654321" }, s.series[1].original)
  end)
end)
