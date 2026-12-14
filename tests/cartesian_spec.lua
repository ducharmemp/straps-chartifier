dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")

local render = require("straps_chartifier.render")

local function input(overrides)
  return vim.tbl_extend("force", {
    kind = "line", style = "ascii", width = 40, height = 9,
    xlim = { 0, 10 }, ylim = { 0, 10 },
    series = { { name = "signal", x = { 0, 10 }, values = { 0, 10 } } },
  }, overrides or {})
end

local function draw(opts)
  local spec = assert(render.normalize(opts))
  return assert(render.render(spec))
end

local function cells(out, row)
  local line = out.lines[row]
  return line:sub(assert(line:find("|", 1, true)) + 1)
end

local function contains(out, needle)
  return table.concat(out.lines, "\n"):find(needle, 1, true) ~= nil
end

local function invalid(opts, message)
  local spec, err = render.normalize(opts)
  assert.is_nil(spec)
  assert.matches(message, err, 1, true)
end

describe("Cartesian charts", function()
  it("validates limits, scales, styles and tick counts", function()
    invalid(input({ xlim = { 9, 1 } }), "xlim must be an increasing pair")
    invalid(input({ ylim = { 1, math.huge } }), "ylim must be an increasing pair")
    invalid(input({ zero_y = true, ylim = { 1, 10 } }), "ylim must include zero")
    invalid(input({ yscale = "log10" }), "ylim must be positive")
    invalid(input({ xscale = "ln" }), "xscale must be linear or log10")
    invalid(input({ style = 0 / 0 }), "style must be braille, block or ascii")
    invalid(input({ ticks = 3.5 }), "ticks must be an integer")
    invalid(input({ grid = "yes" }), "grid must be a boolean")
    invalid({ kind = "line", labels = { "1" }, series = { { values = { 1 } } }, xscale = "log10" }, "requires numeric x")
    invalid({ kind = "bar", labels = { "1" }, series = { { values = { 1 } } }, grid = false }, "only supported")
  end)

  it("validates every datum and reference coordinate on log axes", function()
    invalid(input({ xscale = "log10", xlim = { 1, 10 } }), "series[1].x[1] must be positive")
    invalid(input({ yscale = "log10", ylim = { 1, 10 } }), "series[1].values[1] must be positive")
    local opts = input({ xscale = "log10", xlim = { 1, 10 }, series = { { x = { 1, 10 }, values = { 1, 10 } } } })
    invalid(vim.tbl_extend("force", opts, { references = { { axis = "x", value = 0 } } }), ".value must be positive")
    invalid(vim.tbl_extend("force", opts, { annotations = { { x = -1, y = 1, text = "note" } } }), "coordinates must be positive")
    invalid(vim.tbl_extend("force", opts, { annotations = { { x = 1, y = 1, text = "bad\nline" } } }), "single-line text")
  end)

  it("requires annotation text", function()
    invalid(input({ annotations = { { x = 1, y = 1 } } }), "non-empty single-line text")
  end)

  it("rejects explicit limits that collapse under a log transform", function()
    local limits = { 1e100, 1.0000000000000002e100 }
    assert.is_true(limits[1] < limits[2])
    assert.equals(math.log10(limits[1]), math.log10(limits[2]))
    local series = { { x = limits, values = limits } }
    invalid(input({ series = series, xscale = "log10", xlim = limits }), "xlim endpoints must differ after log10")
    invalid(input({ series = series, yscale = "log10", ylim = limits }), "ylim endpoints must differ after log10")
  end)

  it("uses numeric x spacing and both log transforms without replacing original values", function()
    local opts = input({ kind = "scatter", xscale = "log10", yscale = "log10", xlim = { 1, 100 }, ylim = { 1, 100 },
      ticks = 3, unit = "ms", x_unit = "s", series = { { name = "signal", x = { 1, 10, 100 }, values = { 100, 10, 1 } } } })
    local out = draw(opts)
    assert.equals("*", cells(out, 1):sub(1, 1))
    local middle = math.floor((#cells(out, 5) - 1) / 2 + 0.5) + 1
    assert.equals("*", cells(out, 5):sub(middle, middle))
    assert.equals("*", cells(out, 9):sub(-1))
    assert.matches("10 s", out.lines[11], 1, true)
    assert.equals("signal: x = 10 s, y = 10 ms", out.regions[2].text)
    assert.is_nil(cells(draw(vim.tbl_extend("force", opts, { xscale = "linear", yscale = "linear" })), 5):find("*", 1, true))
  end)

  it("includes zero only when requested and retains numeric positions with optional labels", function()
    local opts = { kind = "line", style = "ascii", width = 30, height = 5, labels = { "early", "near", "late" },
      series = { { x = { 10, 11, 20 }, values = { 10, 15, 20 } } } }
    local auto, zero = draw(opts), draw(vim.tbl_extend("force", opts, { zero_y = true }))
    assert.matches("10|", auto.lines[5], 1, true)
    assert.matches("0|", zero.lines[5], 1, true)
    assert.equals("near", auto.regions[2].label)
    assert.is_true(auto.regions[2].col_start < auto.regions[1].col_start / 2)
  end)

  it("clips an outside-to-outside segment without creating edge points", function()
    local opts = input({ series = { { x = { -10, 20 }, values = { 0, 10 } } } })
    local out = draw(opts)
    assert.same({}, out.regions)
    assert.has_no.errors(function()
      local first, last
      for r = 1, 9 do
        local plot = cells(out, r)
        if plot:sub(1, 1) == "o" then first = r end
        if plot:sub(-1) == "o" then last = r end
      end
      assert.same({ 6, 4 }, { first, last })
    end)
    local missing = draw(input({ series = { { x = { -10, 20 }, values = { -2, -1 } } } }))
    assert.is_false(contains(missing, "o"))
    local corner = draw(input({ series = { { x = { -10, 20 }, values = { 3, 18 } } } }))
    assert.equals(" ", cells(corner, 1):sub(-1))
    assert.matches("o", cells(corner, 1), 1, true)
  end)

  it("clips the horizontal and vertical pieces of a post-step separately", function()
    local opts = input({ kind = "stairs", series = { { x = { -10, 5, 20 }, values = { 2.5, 7.5, 9 } } } })
    local out = draw(opts)
    assert.equals("o", cells(out, 7):sub(1, 1))
    assert.equals("o", cells(out, 3):sub(-1))
    local middle = math.floor((#cells(out, 5) - 1) / 2 + 0.5) + 1
    assert.equals("o", cells(out, 5):sub(middle, middle))
    assert.equals(1, #out.regions)
    assert.equals("series 1: x = 5, y = 7.5", out.regions[1].text)
  end)

  it("clips finite extremes and preserves opposite-sign crossing geometry", function()
    local limit = 1.7976931348623157e308
    local opts = input({ xlim = { -1, 1 }, ylim = { -1, 1 }, series = { { x = { -limit, limit }, values = { -limit, limit } } } })
    local out = draw(opts)
    assert.equals("o", cells(out, 1):sub(-1))
    assert.equals("o", cells(out, 9):sub(1, 1))
    assert.is_false(contains(out, "nan"))
    assert.same({}, out.regions)
    local full = draw({ kind = "line", style = "ascii", height = 3, series = opts.series })
    assert.equals(2, #full.regions)
    assert.is_false(contains(full, "inf"))
    local singleton = draw({ kind = "scatter", style = "ascii", series = { { x = { limit }, values = { limit } } } })
    assert.equals(1, #singleton.regions)
    assert.is_false(contains(singleton, "inf"))
  end)

  it("clips diagonal crossings with distant endpoints in both directions", function()
    for _, endpoints in ipairs({ { -1e20, 2 }, { 2, -1e20 }, { -1e20, 1e17 }, { 1e17, -1e20 } }) do
      local out = draw(input({ xlim = { 0, 1 }, ylim = { 0, 1 }, series = { { x = endpoints, values = endpoints } } }))
      assert.equals("o", cells(out, 1):sub(-1), table.concat(endpoints, ", "))
      assert.equals("o", cells(out, 9):sub(1, 1), table.concat(endpoints, ", "))
      assert.same({}, out.regions)
    end
  end)

  it("clips a segment with one distant endpoint and an offset", function()
    for _, order in ipairs({ { 1, 2 }, { 2, 1 } }) do
      local a, b = unpack(order)
      local x, y = { -2, 1e20 }, { 1, 5e19 }
      local out = draw(input({ series = { { x = { x[a], x[b] }, values = { y[a], y[b] } } } }))
      assert.equals("o", cells(out, 7):sub(1, 1))
      assert.equals("o", cells(out, 3):sub(-1))
      assert.same({}, out.regions)
    end
  end)

  it("draws horizontal grid lines on the printed y tick rows", function()
    local out = draw(input({ kind = "scatter", style = "braille", width = 31, height = 7, grid = true, ticks = 5,
      series = { { x = { -1 }, values = { -1 } } },
    }))
    for i = 1, 7 do
      local label, plot = out.lines[i]:match("^(.-)│(.*)$")
      assert.equals(label:find("%d") ~= nil, plot == ("·"):rep(vim.fn.strdisplaywidth(plot)), "row " .. i)
    end
    local reference = draw(input({ style = "braille", height = 7, ticks = 5, grid = true,
      series = { { x = { -1 }, values = { -1 } } }, references = { { axis = "y", value = 7.5 } },
    }))
    local region = reference.regions[1]
    assert.matches("7.5│", reference.lines[region.row + 1], 1, true)
    local tie = draw(input({ ylim = { 1, 2 }, height = 10, ticks = 7, grid = true,
      series = { { x = { -1 }, values = { -1 } } }, references = { { axis = "y", value = 1 + 1 / 6 } },
    }))
    assert.matches("1.17|", tie.lines[tie.regions[1].row + 1], 1, true)
  end)

  it("uses only the respective axis unit in reference inspection and footers", function()
    local refs = { { axis = "x", value = 3, label = "vertical" }, { axis = "y", value = 7, label = "horizontal" } }
    for _, case in ipairs({ { unit = "ms", x = "x = 3", y = "y = 7 ms" }, { x_unit = "s", x = "x = 3 s", y = "y = 7" },
      { unit = "ms", x_unit = "s", x = "x = 3 s", y = "y = 7 ms" } }) do
      local out = draw(input({ unit = case.unit, x_unit = case.x_unit, references = refs }))
      local by_label = {}
      for _, r in ipairs(out.regions) do
        if r.label then by_label[r.label] = r.text end
      end
      assert.same({ vertical = case.x, horizontal = case.y }, by_label)
      assert.equals(case.x .. ": vertical", out.lines[12])
      assert.equals(case.y .. ": horizontal", out.lines[13])
    end
  end)

  it("draws reference crossings independently of order and repeated references", function()
    local x, y = { axis = "x", value = 5 }, { axis = "y", value = 5 }
    for _, refs in ipairs({ { x, y }, { y, x }, { x, y, x }, { y, x, y } }) do
      local out = draw(input({ kind = "scatter", references = refs }))
      local plot = cells(out, 5)
      local column = math.floor((#plot - 1) / 2 + 0.5) + 1
      assert.equals(("-"):rep(column - 1) .. "+" .. ("-"):rep(#plot - column), plot)
      assert.equals("|", cells(out, 4):sub(column, column))
    end
  end)

  it("draws grids and in-window references and annotations with byte ranges for their markers", function()
    local out = draw(input({ title = "Échelle", style = "block", grid = true, ticks = 5,
      references = { { axis = "x", value = 3, label = "seuil" }, { axis = "y", value = -1, label = "hidden" } },
      annotations = { { x = 1, y = 8, text = "événement" }, { x = 15, y = 2, text = "outside" } },
    }))
    assert.is_true(contains(out, "·"))
    assert.is_true(contains(out, "█"))
    assert.is_true(contains(out, "seuil"))
    assert.is_true(contains(out, "événement"))
    assert.is_false(contains(out, "hidden"))
    assert.is_false(contains(out, "outside"))
    local markers = {}
    for _, r in ipairs(out.regions) do
      local glyph = out.lines[r.row + 1]:sub(r.col_start + 1, r.col_end)
      markers[glyph] = (markers[glyph] or 0) + 1
    end
    assert.same({ ["│"] = 1, ["█"] = 2, ["◆"] = 1 }, markers)
  end)

  it("keeps all original data at a shared rendered cell", function()
    local out = draw(input({ kind = "scatter", series = {
      { name = "α", x = { 2 }, values = { 2.000001 } }, { name = "β", x = { 2 }, values = { 2.000002 } },
    } }))
    local a, b = unpack(out.regions)
    assert.same({ a.row, a.col_start, a.col_end }, { b.row, b.col_start, b.col_end })
    assert.equals("α: x = 2, y = 2.000001", a.text)
    assert.equals("β: x = 2, y = 2.000002", b.text)
    for i = 1, 11 do
      local nonascii = out.lines[i]:find("[\128-\255]")
      assert.is_nil(nonascii)
    end
    assert.equals("* α  * β", out.lines[12])
  end)
end)

describe("Computed reference lines", function()
  local function series_input(refs, extra)
    return vim.tbl_extend("force", input({ xlim = { 0, 10 }, ylim = { 0, 100 }, references = refs,
      series = { { name = "lat", x = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 }, values = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 } },
        { name = "b", x = { 1, 2 }, values = { 40, 60 } } } }), extra or {})
  end

  it("resolves a stat to a value and reports it", function()
    local spec = assert(render.normalize(series_input({ { axis = "y", stat = "mean" } })))
    assert.equals(5.5, spec.references[1].value)
    assert.equals("reference y mean of lat = 5.5", table.concat(spec.report, "; "))
    spec = assert(render.normalize(series_input({ { axis = "y", stat = "max", series = 2 } })))
    assert.equals(60, spec.references[1].value)
    spec = assert(render.normalize(series_input({ { axis = "x", stat = "median" } })))
    assert.equals(5.5, spec.references[1].value)
  end)

  it("labels the drawn line with the stat", function()
    local out = draw(series_input({ { axis = "y", stat = "p90", label = "slow" } }, { unit = "ms" }))
    assert.is_true(contains(out, "y = 9.1 ms (p90 of lat): slow"))
  end)

  it("refuses invalid stat references", function()
    invalid(series_input({ { axis = "y", stat = "mean", value = 3 } }), "references[1] takes exactly one of value or stat")
    invalid(series_input({ { axis = "y", stat = "mode" } }), "references[1].stat must be mean, median, min, max, p90, p95 or p99")
    invalid(series_input({ { axis = "y", stat = "mean", series = 3 } }), "references[1].series must be an integer from 1 to 2")
    invalid(series_input({ { axis = "y", value = 3, series = 1 } }), "references[1].series is only used with stat")
    invalid(series_input({ { axis = "y" } }), "must have axis x or y and exactly one of value or stat")
    invalid({ kind = "line", labels = { "a", "b" }, series = { { values = { 1, 2 } } },
      references = { { axis = "x", stat = "mean" } } }, "references[1] on axis x needs numeric x")
    invalid({ kind = "line", small_multiples = true, labels = { "a", "b" },
      series = { { values = { 1, 2 } }, { values = { 3, 4 } } }, references = { { axis = "y", stat = "mean" } } },
      "references[1].stat cannot be combined with small_multiples")
  end)

  it("refuses a stat reference on a log axis when the referenced series is not positive", function()
    invalid({ kind = "line", yscale = "log10", labels = { "a", "b" }, series = { { values = { 1, 2 } }, { values = { -5, 1 } } },
      references = { { axis = "y", stat = "min", series = 2 } } }, "series[2].values[1] must be positive")
  end)
end)
