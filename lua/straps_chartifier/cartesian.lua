local stats = require("straps_chartifier.stats")

local M = {}

local kinds = { line = true, scatter = true, stairs = true }
local options = { "xlim", "ylim", "zero_y", "xscale", "yscale", "ticks", "grid", "style", "references", "annotations" }
local styles = { braille = { 2, 4 }, block = { 1, 1 }, ascii = { 1, 1 } }
local braille_bits = { { 1, 2, 4, 64 }, { 8, 16, 32, 128 } }
local log_limit = math.log10(1.7976931348623157e308)
local log_min = math.log10(5e-324)
local trend_fits = { linear = true, exponential = true, power = true, logarithmic = true, moving_average = true }
local reference_stats = { mean = true, median = true, min = true, max = true, p90 = true, p95 = true, p99 = true }
local trend_only = "trend is only supported for line and scatter"

local function finite(n)
  return type(n) == "number" and n == n and math.abs(n) < math.huge
end

local function array(t)
  if type(t) ~= "table" then return false end
  local n = 0
  for k in pairs(t) do
    if not finite(k) or k < 1 or k > #t or k % 1 ~= 0 then return false end
    n = n + 1
  end
  return n == #t
end

local function text(s)
  return type(s) == "string" and s ~= "" and not s:find("%c")
end

local function validate_trend(spec, input)
  local trend = input.trend
  if trend == nil then return true end
  if spec.kind == "stairs" then return nil, trend_only end
  if type(trend) ~= "table" or not trend_fits[trend.fit] then
    return nil, "trend.fit must be linear, exponential, power, logarithmic or moving_average"
  end
  for key in pairs(trend) do
    if key ~= "fit" and key ~= "window" then return nil, "trend accepts only fit and window" end
  end
  if input.sort ~= nil and input.sort ~= "none" then return nil, "trend cannot be combined with sort" end
  local moving = trend.fit == "moving_average"
  if moving and spec.kind ~= "line" then return nil, "trend.fit=moving_average is only supported for line" end
  if not moving and trend.window ~= nil then return nil, "trend.window is only used by moving_average" end
  for i, series in ipairs(spec.series) do
    local where = ("series[%d]"):format(i)
    if moving then
      local w = trend.window
      if not finite(w) or w % 1 ~= 0 or w < 2 or w >= #series.values then
        return nil, ("trend.window must be an integer from 2 to %d for %s"):format(#series.values - 1, where)
      end
      series.fit = { kind = "moving_average", window = w, averages = stats.moving_average(series.values, w) }
    else
      local xs, distinct = {}, false
      for j, y in ipairs(series.values) do
        local x = series.x and series.x[j] or j
        xs[j] = x
        if x ~= xs[1] then distinct = true end
        if (trend.fit == "exponential" or trend.fit == "power") and y <= 0 then
          return nil, ("%s.values[%d] must be positive for a %s trend"):format(where, j, trend.fit)
        end
        if (trend.fit == "power" or trend.fit == "logarithmic") and x <= 0 then
          return nil, ("%s.x[%d] must be positive for a %s trend"):format(where, j, trend.fit)
        end
      end
      if not distinct then return nil, where .. " needs at least two distinct x values for a trend" end
      local fit = stats.fit(trend.fit, xs, series.values)
      if not finite(fit.ln_a or fit.a) or not finite(fit.b) or not finite(fit.r2) then
        return nil, where .. " has no finite " .. trend.fit .. " fit"
      end
      fit.lo, fit.hi = math.huge, -math.huge
      for _, x in ipairs(xs) do fit.lo, fit.hi = math.min(fit.lo, x), math.max(fit.hi, x) end
      series.fit = fit
    end
  end
  return true
end

local function resolve_stat(spec, ref, where)
  if ref.value ~= nil then return nil, where .. " takes exactly one of value or stat" end
  if not reference_stats[ref.stat] then return nil, where .. ".stat must be mean, median, min, max, p90, p95 or p99" end
  if spec.small_multiples then return nil, where .. ".stat cannot be combined with small_multiples" end
  local index = ref.series or 1
  if not finite(index) or index % 1 ~= 0 or index < 1 or index > #spec.series then
    return nil, ("%s.series must be an integer from 1 to %d"):format(where, #spec.series)
  end
  local series = spec.series[index]
  local data = series.values
  if ref.axis == "x" then data = series.x end
  if not data then return nil, where .. " on axis x needs numeric x" end
  return stats.stat(ref.stat, data), ref.stat .. " of " .. series.name
end

function M.validate(spec, input)
  if not kinds[spec.kind] then
    if input.trend ~= nil then return nil, trend_only end
    for _, key in ipairs(options) do
      if input[key] ~= nil then return nil, key .. " is only supported for line, scatter and stairs" end
    end
    return true
  end

  for _, key in ipairs({ "zero_y", "grid" }) do
    if input[key] ~= nil and type(input[key]) ~= "boolean" then return nil, key .. " must be a boolean" end
    spec[key] = input[key]
  end
  if input.style ~= nil and (type(input.style) ~= "string" or not styles[input.style]) then
    return nil, "style must be braille, block or ascii"
  end
  spec.style = input.style or "braille"
  if input.ticks ~= nil and (not finite(input.ticks) or input.ticks % 1 ~= 0 or input.ticks < 2 or input.ticks > 10) then
    return nil, "ticks must be an integer from 2 to 10"
  end
  spec.ticks = input.ticks

  for _, axis in ipairs({ "x", "y" }) do
    local sk, lk = axis .. "scale", axis .. "lim"
    local scale, lim = input[sk], input[lk]
    if scale ~= nil and scale ~= "linear" and scale ~= "log10" then return nil, sk .. " must be linear or log10" end
    if lim ~= nil then
      if not array(lim) or #lim ~= 2 or not finite(lim[1]) or not finite(lim[2]) or lim[1] >= lim[2] then
        return nil, lk .. " must be an increasing pair of finite numbers"
      end
      if scale == "log10" then
        if lim[1] <= 0 then return nil, lk .. " must be positive for " .. sk .. "=log10" end
        if math.log10(lim[1]) == math.log10(lim[2]) then return nil, lk .. " endpoints must differ after log10" end
      end
      if axis == "y" and spec.zero_y and (lim[1] > 0 or lim[2] < 0) then return nil, "ylim must include zero when zero_y is true" end
      spec[lk] = { lim[1], lim[2] }
    end
    if scale == "log10" then
      if axis == "x" and not spec.series[1].x then return nil, "xscale=log10 requires numeric x" end
      if axis == "y" and spec.zero_y then return nil, "zero_y cannot be used with yscale=log10" end
      for i, series in ipairs(spec.series) do
        local key = axis == "x" and "x" or "values"
        for j, v in ipairs(series[key]) do
          if v <= 0 then return nil, ("series[%d].%s[%d] must be positive for %s=log10"):format(i, key, j, sk) end
        end
      end
    end
    spec[sk] = scale or "linear"
  end

  if input.references ~= nil and not array(input.references) then return nil, "references must be an array" end
  spec.references = {}
  for i, ref in ipairs(input.references or {}) do
    local where = ("references[%d]"):format(i)
    if type(ref) ~= "table" or (ref.axis ~= "x" and ref.axis ~= "y") then
      return nil, where .. " must have axis x or y and exactly one of value or stat"
    end
    local value, derived = ref.value, nil
    if ref.stat ~= nil then
      value, derived = resolve_stat(spec, ref, where)
      if not value then return nil, derived end
    elseif ref.series ~= nil then
      return nil, where .. ".series is only used with stat"
    end
    if not finite(value) then return nil, where .. " must have axis x or y and exactly one of value or stat" end
    if ref.label ~= nil and not text(ref.label) then return nil, where .. ".label must be non-empty single-line text" end
    if spec[ref.axis .. "scale"] == "log10" and value <= 0 then
      return nil, where .. ".value must be positive on a log10 axis"
    end
    spec.references[i] = { axis = ref.axis, value = value, label = ref.label, derived = derived }
    if derived then
      spec.report[#spec.report + 1] = ("reference %s %s = %s"):format(ref.axis, derived, stats.number(value))
    end
  end

  if input.annotations ~= nil and not array(input.annotations) then return nil, "annotations must be an array" end
  spec.annotations = {}
  for i, note in ipairs(input.annotations or {}) do
    local where = ("annotations[%d]"):format(i)
    if type(note) ~= "table" or not finite(note.x) or not finite(note.y) or not text(note.text) then
      return nil, where .. " must have finite x and y and non-empty single-line text"
    end
    if (spec.xscale == "log10" and note.x <= 0) or (spec.yscale == "log10" and note.y <= 0) then
      return nil, where .. " coordinates must be positive on log10 axes"
    end
    spec.annotations[i] = { x = note.x, y = note.y, text = note.text }
  end
  return validate_trend(spec, input)
end

local function round(n)
  return math.floor(n + 0.5)
end

local function fraction(v, lo, hi)
  local num, den = v - lo, hi - lo
  if den == math.huge or den == -math.huge then
    num, den = v / 2 - lo / 2, hi / 2 - lo / 2
  end
  return num / den
end

local function blend(a, b, t)
  if a == b then return a end
  if t < 0.5 then
    if finite(b - a) then return a + t * (b - a) end
    return a + (2 * t) * (b / 2 - a / 2)
  end
  if finite(a - b) then return b + (1 - t) * (a - b) end
  return b + (2 * (1 - t)) * (a / 2 - b / 2)
end

local function mid(a, b)
  local sum = a + b
  if finite(sum) then return sum / 2 end
  return a / 2 + b / 2
end

local function intersect(a, b, u, v, boundary)
  if a == u and b == v then return boundary end
  local t = fraction(boundary, a, b)
  if t < 0.25 then return blend(u, v, t) end
  if t > 0.75 then return blend(v, u, fraction(boundary, b, a)) end
  local delta = (boundary - mid(a, b)) / (b / 2 - a / 2)
  if not finite(delta) then return blend(u, v, t) end
  local dv = v - u
  if finite(dv) then return mid(u, v) + (delta * dv) / 2 end
  return mid(u, v) + delta * (v / 2 - u / 2)
end

local function outside(x, y, xa, ya)
  if x < xa.lo then return "left" end
  if x > xa.hi then return "right" end
  if y < ya.lo then return "bottom" end
  if y > ya.hi then return "top" end
end

local function clip(x0, y0, x1, y1, xa, ya)
  local ax, ay, bx, by = x0, y0, x1, y1
  for _ = 1, 8 do
    if (ax < xa.lo and bx < xa.lo) or (ax > xa.hi and bx > xa.hi)
      or (ay < ya.lo and by < ya.lo) or (ay > ya.hi and by > ya.hi) then return end
    local a, b = outside(ax, ay, xa, ya), outside(bx, by, xa, ya)
    if not a and not b then return ax, ay, bx, by end
    local side, x, y = a or b
    if side == "left" or side == "right" then
      x = side == "left" and xa.lo or xa.hi
      y = intersect(x0, x1, y0, y1, x)
    else
      y = side == "bottom" and ya.lo or ya.hi
      x = intersect(y0, y1, x0, x1, y)
    end
    if not finite(x) or not finite(y) then return end
    if a then ax, ay = x, y else bx, by = x, y end
  end
end

local function transform(v, scale)
  return scale == "log10" and math.log10(v) or v
end

local function axis_range(spec, axis)
  local scale, lim = spec[axis .. "scale"], spec[axis .. "lim"]
  local lo, hi = math.huge, -math.huge
  local ordinal = axis == "x" and not spec.series[1].x
  if lim then
    lo, hi = lim[1], lim[2]
  else
    for _, s in ipairs(spec.series) do
      local data = axis == "y" and s.values or s.x or s.values
      for i, v in ipairs(data) do
        if ordinal then v = i end
        lo, hi = math.min(lo, v), math.max(hi, v)
      end
    end
    if axis == "y" and spec.zero_y then lo, hi = math.min(lo, 0), math.max(hi, 0) end
  end
  local raw_lo, raw_hi = lo, hi
  lo, hi = transform(lo, scale), transform(hi, scale)
  if lo == hi then
    if ordinal and not lim then
      hi = lo + 1
    elseif scale == "log10" then
      lo, hi = math.max(log_min, lo - 1), math.min(log_limit, hi + 1)
    elseif not finite(lo + 1) or lo + 1 == lo then
      local gap = math.abs(lo) / 2
      if lo > 0 then lo = lo - gap else hi = hi + gap end
    else
      lo, hi = lo - 1, hi + 1
    end
    if not lim then raw_lo, raw_hi = nil, nil end
  end
  return { lo = lo, hi = hi, raw_lo = raw_lo, raw_hi = raw_hi, scale = scale, ordinal = ordinal }
end

local function invert(axis, value)
  if axis.scale ~= "log10" then return value end
  if value >= log_limit then return 1.7976931348623157e308 end
  if value <= log_min then return 5e-324 end
  return 10 ^ value
end

local function exact(v, unit)
  local s = tostring(v)
  if tonumber(s) ~= v then s = ("%.17g"):format(v) end
  if unit then s = s .. (unit:match("^%a") and " " or "") .. unit end
  return s
end

local function reference_text(spec, ref)
  local unit
  if ref.axis == "x" then unit = spec.x_unit else unit = spec.unit end
  if not ref.derived then return ref.axis .. " = " .. exact(ref.value, unit) end
  local text = stats.number(ref.value)
  if unit then text = text .. (unit:match("^%a") and " " or "") .. unit end
  return ref.axis .. " = " .. text .. " (" .. ref.derived .. ")"
end

local function trend_label(fit, ascii)
  local text
  if fit.kind == "moving_average" then
    text = ("moving average, window %d"):format(fit.window)
  else
    text = ("%s %s (R² %s)"):format(fit.kind, stats.describe(fit), stats.number(fit.r2))
  end
  if ascii then text = text:gsub("·", "*"):gsub("²", "^2"):gsub("−", "-") end
  return text
end

local function axis_ticks(axis, count, h, unit)
  local ticks, values = {}, {}
  for i = 0, count - 1 do
    local f = i / (count - 1)
    local coordinate = blend(axis.lo, axis.hi, f)
    local v = i == 0 and axis.raw_lo or (i == count - 1 and axis.raw_hi or nil)
    v = v or invert(axis, coordinate)
    local position = math.max(axis.lo, math.min(axis.hi, transform(v, axis.scale)))
    ticks[#ticks + 1], values[#values + 1] = { f = f, position = position }, v
  end
  local digits = h.significant_digits(values)
  for i, tick in ipairs(ticks) do tick.text = h.with_unit(values[i], unit, digits) end
  return ticks
end

local function plot_segment(grid, x0, y0, x1, y1, owner, dotted)
  local dx, dy = math.abs(x1 - x0), -math.abs(y1 - y0)
  local sx, sy = x0 < x1 and 1 or -1, y0 < y1 and 1 or -1
  local err = dx + dy
  while true do
    if not dotted then
      grid[y0][x0] = owner
    elseif not dotted.last or dotted.last[1] ~= x0 or dotted.last[2] ~= y0 then
      if dotted.n % 2 == 0 then grid[y0][x0], dotted.drawn = owner, { x0, y0 } end
      dotted.n, dotted.last = dotted.n + 1, { x0, y0 }
    end
    if x0 == x1 and y0 == y1 then break end
    local e2 = 2 * err
    if e2 >= dy then err, x0 = err + dy, x0 + sx end
    if e2 <= dx then err, y0 = err + dx, y0 + sy end
  end
end

local function utf8_braille(bits)
  local cp = 0x2800 + bits
  return string.char(0xE0 + math.floor(cp / 0x1000), 0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
end

local function region(out, row, col, glyph, content, label)
  out.regions[#out.regions + 1] = { row = row, col_start = col, col_end = col + #glyph, text = content, label = label }
end

local function append_span(spans, col, glyph, group)
  local last = spans[#spans]
  if last and last[2] == col and last[3] == group then
    last[2] = col + #glyph
  else
    spans[#spans + 1] = { col, col + #glyph, group }
  end
end

local function draw_legend(out, spec, h)
  if spec.style ~= "ascii" then return h.add_legend(out, spec.series) end
  if #spec.series < 2 then return end
  local line, spans = "", {}
  for i, s in ipairs(spec.series) do
    if i > 1 then line = line .. "  " end
    spans[#spans + 1] = { #line, #line + 1, h.series_group(i) }
    line = line .. "* " .. s.name
  end
  h.add_line(out, line, spans)
end

local function axis_labels(out, h, width, gutter, ticks)
  local left, right = ticks[1].text, ticks[#ticks].text
  local lw, rw = vim.fn.strdisplaywidth(left), vim.fn.strdisplaywidth(right)
  local parts, cursor, right_at = { (" "):rep(gutter + 1), left }, lw, width - rw
  if right_at <= lw then
    h.add_line(out, parts[1] .. left .. ".." .. right)
    return
  end
  for i = 2, #ticks - 1 do
    local tick = ticks[i]
    local tw = vim.fn.strdisplaywidth(tick.text)
    local pos = round(tick.f * (width - 1) - tw / 2)
    if pos > cursor and pos + tw < right_at then
      parts[#parts + 1] = (" "):rep(pos - cursor) .. tick.text
      cursor = pos + tw
    end
  end
  parts[#parts + 1] = (" "):rep(right_at - cursor) .. right
  h.add_line(out, table.concat(parts))
end

function M.render(out, spec, h)
  out.regions = out.regions or {}
  local xa, ya = axis_range(spec, "x"), axis_range(spec, "y")
  local style, height = spec.style, spec.height
  local ascii = style == "ascii"
  local shown = spec.labels and h.fit_labels(spec.labels, spec.width, 0, ascii and "..." or nil)
  local vaxis, corner, haxis = ascii and "|" or "│", ascii and "+" or "└", ascii and "-" or "─"
  local sx, sy = unpack(styles[style])
  local maxy = height * sy - 1
  local function pixel_y(y) return round(fraction(y, ya.hi, ya.lo) * maxy) end
  local function cell_y(y) return math.floor(pixel_y(y) / sy) end
  local count = spec.ticks or (spec.grid and 5 or 2)
  local xticks, yticks = axis_ticks(xa, count, h, spec.x_unit), axis_ticks(ya, count, h, spec.unit)
  local gutter, labels_y = 0, {}
  for i = #yticks, 1, -1 do
    local tick = yticks[i]
    local r = cell_y(tick.position)
    gutter = math.max(gutter, vim.fn.strdisplaywidth(tick.text))
    if not labels_y[r] or i == 1 and r > 0 then labels_y[r] = tick.text end
  end
  local width = math.max(2, spec.width - gutter - 1)
  local maxx = width * sx - 1
  local grid, trend, marks, data, backdrop, overlays = {}, {}, {}, {}, {}, {}
  for y = 0, maxy do grid[y], trend[y] = {}, {} end
  for r = 0, height - 1 do marks[r], data[r], backdrop[r], overlays[r] = {}, {}, {}, {} end
  local function pixel_x(x) return round(fraction(x, xa.lo, xa.hi) * maxx) end
  local function cell_x(x) return math.floor(pixel_x(x) / sx) end
  local function segment(x0, y0, x1, y1, owner)
    local a, b, c, d = clip(x0, y0, x1, y1, xa, ya)
    if a then plot_segment(grid, pixel_x(a), pixel_y(b), pixel_x(c), pixel_y(d), owner) end
  end
  local function inspect(r, c, value, label)
    data[r][c] = data[r][c] or {}
    data[r][c][#data[r][c] + 1] = { value, label }
  end
  local function overlay(r, c, glyph, owner)
    overlays[r][c] = { glyph, owner }
  end
  local function reference(r, c, glyph)
    local existing = overlays[r][c]
    if existing and existing[1] ~= glyph then glyph = ascii and "+" or "┼" end
    overlay(r, c, glyph, "StrapsChartAxis")
  end
  if spec.grid then
    for _, tick in ipairs(xticks) do
      local c = math.floor(round(tick.f * maxx) / sx)
      for r = 0, height - 1 do backdrop[r][c] = true end
    end
    for r in pairs(labels_y) do
      for c = 0, width - 1 do backdrop[r][c] = true end
    end
  end
  for _, ref in ipairs(spec.references) do
    local axis = ref.axis == "x" and xa or ya
    local value = transform(ref.value, axis.scale)
    if value >= axis.lo and value <= axis.hi then
      local content = reference_text(spec, ref)
      if ref.axis == "x" then
        local c = cell_x(value)
        for r = 0, height - 1 do reference(r, c, vaxis) end
        inspect(0, c, content, ref.label)
      else
        local r = cell_y(value)
        for c = 0, width - 1 do reference(r, c, haxis) end
        inspect(r, width - 1, content, ref.label)
      end
    end
  end

  local scatter = spec.kind == "scatter"
  local marker_size = scatter and style == "braille" and 2 or 1
  local positions, labels = {}, {}
  for owner, s in ipairs(spec.series) do
    local px, py
    for i, yval in ipairs(s.values) do
      local xval = s.x and s.x[i] or i
      local x, y = transform(xval, xa.scale), transform(yval, ya.scale)
      if px then
        if spec.kind == "stairs" then
          segment(px, py, x, py, owner)
          segment(x, py, x, y, owner)
        elseif not scatter then
          segment(px, py, x, y, owner)
        end
      end
      if not outside(x, y, xa, ya) then
        local ix, iy = math.min(maxx + 1 - marker_size, pixel_x(x)), math.min(maxy + 1 - marker_size, pixel_y(y))
        for dx = 0, marker_size - 1 do
          for dy = 0, marker_size - 1 do grid[iy + dy][ix + dx] = owner end
        end
        local label = spec.labels and spec.labels[i]
        local content = s.name .. ": x = " .. exact(xval, spec.x_unit) .. ", y = " .. exact(yval, spec.unit)
        if s.original and s.original[i] then content = content .. " (" .. s.original[i] .. ")" end
        if label and shown[i] ~= label then content = label .. " · " .. content end
        local r, c = math.floor(iy / sy), math.floor(ix / sx)
        inspect(r, c, content, label)
        marks[r][c] = true
      end
      if owner == 1 and spec.labels and x >= xa.lo and x <= xa.hi then
        positions[#positions + 1], labels[#labels + 1] = cell_x(x), shown[i]
      end
      px, py = x, y
    end
  end

  for owner, s in ipairs(spec.series) do
    local fit = s.fit
    if fit then
      local state, prev = { n = 0 }, nil
      local function visit(x, y)
        local tx, ty
        if y and finite(y) and (ya.scale ~= "log10" or y > 0) and (xa.scale ~= "log10" or x > 0) then
          tx, ty = transform(x, xa.scale), transform(y, ya.scale)
        end
        if not (tx and finite(tx) and finite(ty)) then
          prev = nil
          return
        end
        if prev then
          local a, b, c, d = clip(prev[1], prev[2], tx, ty, xa, ya)
          if a then plot_segment(trend, pixel_x(a), pixel_y(b), pixel_x(c), pixel_y(d), owner, state) end
        end
        prev = { tx, ty }
      end
      if fit.kind == "moving_average" then
        for i = fit.window, #s.values do visit(s.x and s.x[i] or i, fit.averages[i]) end
      else
        local lo = math.max(xa.lo, transform(fit.lo, xa.scale))
        local hi = math.min(xa.hi, transform(fit.hi, xa.scale))
        if lo <= hi then
          for p = pixel_x(lo), pixel_x(hi) do
            local x = invert(xa, math.max(lo, math.min(hi, blend(xa.lo, xa.hi, p / math.max(1, maxx)))))
            visit(x, fit.predict(x))
          end
        end
      end
      if state.drawn then
        inspect(math.floor(state.drawn[2] / sy), math.floor(state.drawn[1] / sx), s.name .. " trend: " .. trend_label(fit, ascii))
      end
    end
  end

  for _, note in ipairs(spec.annotations) do
    local x, y = transform(note.x, xa.scale), transform(note.y, ya.scale)
    if not outside(x, y, xa, ya) then
      local r, c = cell_y(y), cell_x(x)
      overlay(r, c, ascii and "@" or "◆", "StrapsChartTitle")
      inspect(r, c, "x = " .. exact(note.x, spec.x_unit) .. ", y = " .. exact(note.y, spec.unit), note.text)
    end
  end

  for r = 0, height - 1 do
    local label = labels_y[r] or ""
    local prefix = (" "):rep(gutter - vim.fn.strdisplaywidth(label)) .. label .. vaxis
    local parts, spans, col = { prefix }, {}, #prefix
    local row = #out.lines
    for c = 0, width - 1 do
      local bits, owner, trend_owner, trend_bits = 0, nil, nil, {}
      for dx = 0, sx - 1 do
        for dy = 0, sy - 1 do
          local bit = braille_bits[dx + 1][dy + 1]
          local dot = grid[r * sy + dy][c * sx + dx]
          local tdot = trend[r * sy + dy][c * sx + dx]
          if dot then
            bits, owner = bits + bit, dot
          elseif tdot then
            trend_bits[tdot], trend_owner = (trend_bits[tdot] or 0) + bit, tdot
          end
        end
      end
      bits = bits + (trend_bits[owner or trend_owner] or 0)
      local above = overlays[r][c]
      local glyph, group = " ", nil
      if above and (above[2] ~= "StrapsChartAxis" or not owner) then
        glyph, group = above[1], above[2]
      elseif owner then
        glyph = style == "braille" and utf8_braille(bits) or (ascii and (marks[r][c] and "*" or "o") or "█")
        group = h.series_group(owner)
      elseif trend_owner then
        glyph = style == "braille" and utf8_braille(bits) or (ascii and "~" or "░")
        group = h.series_group(trend_owner)
      elseif backdrop[r][c] then
        glyph, group = ascii and "." or "·", "StrapsChartAxis"
      end
      if group then append_span(spans, col, glyph, group) end
      for _, info in ipairs(data[r][c] or {}) do region(out, row, col, glyph, info[1], info[2]) end
      parts[#parts + 1] = glyph
      col = col + #glyph
    end
    h.add_line(out, table.concat(parts), spans)
  end
  local axis_line = (" "):rep(gutter) .. corner .. haxis:rep(width)
  h.add_line(out, axis_line, { { gutter, #axis_line, "StrapsChartAxis" } })
  if xa.ordinal then
    h.label_row(out, gutter, positions, width, labels)
  else
    axis_labels(out, h, width, gutter, xticks)
  end
  for _, ref in ipairs(spec.references) do
    local axis = ref.axis == "x" and xa or ya
    local v = transform(ref.value, axis.scale)
    if ref.label and v >= axis.lo and v <= axis.hi then
      h.add_line(out, reference_text(spec, ref) .. ": " .. ref.label)
    end
  end
  for _, note in ipairs(spec.annotations) do
    if not outside(transform(note.x, xa.scale), transform(note.y, ya.scale), xa, ya) then
      h.add_line(out, (ascii and "@ " or "◆ ") .. note.text)
    end
  end
  local trend_glyph = ascii and "~" or (style == "block" and "░" or "┄")
  for i, s in ipairs(spec.series) do
    if s.fit then
      h.add_line(out, trend_glyph .. " " .. s.name .. ": " .. trend_label(s.fit, ascii),
        { { 0, #trend_glyph, h.series_group(i) } })
    end
  end
  draw_legend(out, spec, h)
  return out
end

return M
