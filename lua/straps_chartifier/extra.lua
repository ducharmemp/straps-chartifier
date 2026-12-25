local M = {}

local stats = require("straps_chartifier.stats")

local function finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function single_line(v)
  return type(v) == "string" and not v:find("[%z\r\n]")
end

local function array(t)
  if type(t) ~= "table" then return false end
  local n = 0
  for k in pairs(t) do
    if type(k) ~= "number" or k < 1 or k ~= math.floor(k) then return false end
    n = n + 1
  end
  return n == #t
end

function M.normalize(spec, input, config)
  config = config or {}
  local max = config.max_bars or 60
  if input.sort ~= nil and input.sort ~= "none" and input.sort ~= "asc" and input.sort ~= "desc" then
    return nil, 'sort must be "none", "asc" or "desc"'
  end
  if input.sort ~= nil and input.sort ~= "none" then
    return nil, spec.kind .. " does not support sort"
  end
  if spec.kind == "boxplot" then
    if #spec.series > max then return nil, ("%d series exceed max_bars=%d"):format(#spec.series, max) end
    for i, s in ipairs(spec.series) do
      if not array(input.series[i].values) or #s.values == 0 then
        return nil, ("series[%d] needs a non-empty array of samples"):format(i)
      end
    end
  elseif spec.kind == "heatmap" then
    if not array(input.labels) or #input.labels == 0 then return nil, "labels must be a non-empty array of strings" end
    if #input.labels > max then return nil, ("%d labels exceed max_bars=%d"):format(#input.labels, max) end
    if #spec.series > max then return nil, ("%d series exceed max_bars=%d"):format(#spec.series, max) end
    spec.labels = {}
    for i, label in ipairs(input.labels) do
      if not single_line(label) then return nil, ("labels[%d] must be single-line text"):format(i) end
      spec.labels[i] = label
    end
    for i, s in ipairs(spec.series) do
      if not array(input.series[i].values) or #s.values ~= #spec.labels then
        return nil, ("series[%d] must have %d values"):format(i, #spec.labels)
      end
    end
  elseif spec.kind == "timeline" then
    if not array(input.spans) or #input.spans == 0 then return nil, "spans must be a non-empty array" end
    if #input.spans > max then return nil, ("%d spans exceed max_bars=%d"):format(#input.spans, max) end
    spec.spans = {}
    for i, span in ipairs(input.spans) do
      if type(span) ~= "table" or type(span.label) ~= "string" or not finite(span.start) or not finite(span.finish) then
        return nil, ("spans[%d] needs a string label and finite start and finish"):format(i)
      end
      if not single_line(span.label) then return nil, ("spans[%d].label must be single-line text"):format(i) end
      if span.start < 0 or span.start > span.finish then
        return nil, ("spans[%d] requires 0 <= start <= finish"):format(i)
      end
      spec.spans[i] = { label = span.label, start = span.start, finish = span.finish }
    end
  end
  return spec
end

function M.box(samples)
  local values = stats.sorted(samples)
  local q1, median, q3 = stats.quantile(values, .25), stats.quantile(values, .5), stats.quantile(values, .75)
  local iqr = q3 - q1
  local low, high = 1, #values
  while low < #values and values[low] < q1 - 1.5 * iqr do low = low + 1 end
  while high > 1 and values[high] > q3 + 1.5 * iqr do high = high - 1 end
  return { values = values, q1 = q1, median = median, q3 = q3, low_index = low, high_index = high,
    low = values[low], high = values[high], outliers = (low - 1) + (#values - high) }
end

local function position(value, lo, hi, width)
  if lo == hi then return 1 end
  local range = hi - lo
  local ratio = range == math.huge and (value / 2 - lo / 2) / (hi / 2 - lo / 2) or (value - lo) / range
  return math.max(1, math.min(width, 1 + math.floor(ratio * (width - 1) + 0.5)))
end

local function region(out, row, first, last, text, label)
  out.regions = out.regions or {}
  out.regions[#out.regions + 1] = { row = row, col_start = first, col_end = last, text = text, label = label }
end

local function named(shown, label, text)
  return shown == label and text or label .. ": " .. text
end

local function add_range(out, spec, h, labelw, lo, hi)
  local digits = h.significant_digits({ lo, hi })
  h.add_line(out, string.rep(" ", labelw + 2) .. h.with_unit(lo, spec.unit, digits) .. " – " .. h.with_unit(hi, spec.unit, digits))
end

local function render_boxplot(out, spec, h)
  local lo, hi, labelw = math.huge, -math.huge, 0
  local names = h.fit_labels(vim.tbl_map(function(s) return s.name end, spec.series), spec.width)
  for i, s in ipairs(spec.series) do
    labelw = math.max(labelw, h.dwidth(names[i]))
    for _, v in ipairs(s.values) do lo, hi = math.min(lo, v), math.max(hi, v) end
  end
  local width = math.max(1, spec.width - labelw - 3)
  for i, s in ipairs(spec.series) do
    local box = M.box(s.values)
    local values, q1, median, q3, low, high = box.values, box.q1, box.median, box.q3, box.low_index, box.high_index
    local cells = {}
    for j = 1, width do cells[j] = " " end
    local a, b = position(values[low], lo, hi, width), position(values[high], lo, hi, width)
    for j = a, b do cells[j] = "─" end
    local c, d = position(q1, lo, hi, width), position(q3, lo, hi, width)
    for j = c, d do cells[j] = "━" end
    for j, v in ipairs(values) do
      if j < low or j > high then cells[position(v, lo, hi, width)] = "•" end
    end
    cells[position(median, lo, hi, width)] = "┃"
    local prefix = h.pad_right(names[i], labelw) .. " │"
    local chart = table.concat(cells)
    h.add_line(out, prefix .. chart, { { #prefix, #prefix + #chart, h.series_group(i) } })
    local row = #out.lines - 1
    for _, v in ipairs(s.values) do
      local col = position(v, lo, hi, width)
      local first = #prefix
      for j = 1, col - 1 do first = first + #cells[j] end
      region(out, row, first, first + #cells[col], named(names[i], s.name, h.exact_number(v)), s.name)
    end
  end
  add_range(out, spec, h, labelw, lo, hi)
end

local function render_heatmap(out, spec, h)
  local function value_text(v)
    local text = h.exact_number(v)
    if not spec.unit or spec.unit == "" then return text end
    return text .. (spec.unit:match("^%a") and " " or "") .. spec.unit
  end
  local labelw, shown = 0, h.fit_labels(spec.labels, spec.width)
  for i in ipairs(spec.labels) do
    labelw = math.max(labelw, h.dwidth(shown[i]))
  end
  local widths, cells = {}, {}
  local lo, hi = math.huge, -math.huge
  for _, s in ipairs(spec.series) do
    for _, v in ipairs(s.values) do lo, hi = math.min(lo, v), math.max(hi, v) end
  end
  local function shade(v)
    local n = lo == hi and 4 or position(v, lo, hi, 8)
    return "StrapsChartHeat" .. n
  end
  for j, s in ipairs(spec.series) do
    widths[j], cells[j] = h.dwidth(s.name), {}
    for i, v in ipairs(s.values) do
      local text = value_text(v)
      local width = h.dwidth(text)
      cells[j][i] = { text = text, width = width, group = shade(v) }
      widths[j] = math.max(widths[j], width)
    end
  end
  local header = string.rep(" ", labelw) .. "  "
  for j, s in ipairs(spec.series) do header = header .. (j > 1 and "  " or "") .. h.pad_left(s.name, widths[j]) end
  h.add_line(out, header)
  for i, label in ipairs(spec.labels) do
    local line = h.pad_right(shown[i], labelw) .. "  "
    local entries, spans = {}, {}
    for j, column in ipairs(cells) do
      if j > 1 then line = line .. "  " end
      local cell = column[i]
      line = line .. string.rep(" ", widths[j] - cell.width)
      local first = #line
      line = line .. cell.text
      entries[#entries + 1] = { first, #line, named(shown[i], label, cell.text), label }
      spans[#spans + 1] = { first, #line, cell.group }
    end
    h.add_line(out, line, spans)
    for _, e in ipairs(entries) do region(out, #out.lines - 1, e[1], e[2], e[3], e[4]) end
  end
end

local function render_timeline(out, spec, h)
  local lo, hi, labelw = math.huge, -math.huge, 0
  local shown = h.fit_labels(vim.tbl_map(function(s) return s.label end, spec.spans), spec.width)
  for i, s in ipairs(spec.spans) do
    lo, hi = math.min(lo, s.start), math.max(hi, s.finish)
    labelw = math.max(labelw, h.dwidth(shown[i]))
  end
  local width = math.max(1, spec.width - labelw - 3)
  for i, s in ipairs(spec.spans) do
    local a, b = position(s.start, lo, hi, width), position(s.finish, lo, hi, width)
    local prefix = h.pad_right(shown[i], labelw) .. " │" .. string.rep(" ", a - 1)
    local bar = string.rep("━", b - a + 1)
    local text = h.exact_number(s.start) .. " – " .. h.exact_number(s.finish)
    h.add_line(out, prefix .. bar, { { #prefix, #prefix + #bar, h.series_group(i) } })
    region(out, #out.lines - 1, #prefix, #prefix + #bar, named(shown[i], s.label, text), s.label)
  end
  add_range(out, spec, h, labelw, lo, hi)
end

function M.render(out, spec, helpers)
  if spec.kind == "boxplot" then render_boxplot(out, spec, helpers)
  elseif spec.kind == "heatmap" then render_heatmap(out, spec, helpers)
  elseif spec.kind == "timeline" then render_timeline(out, spec, helpers) end
  return out
end

return M
