local M = {}

M.KINDS = { "bar", "stacked", "diverging", "column", "stacked_column", "line", "scatter", "sparkline", "histogram",
  "stairs", "boxplot", "heatmap", "timeline" }
local CARTESIAN = { line = true, scatter = true, stairs = true }
local EXTRA = { boxplot = true, heatmap = true, timeline = true }

local KIND_SET = {}
for _, k in ipairs(M.KINDS) do KIND_SET[k] = true end

local LOWER = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }
local LEFT = { "▏", "▎", "▍", "▌", "▋", "▊", "▉" }
local HALF_RIGHT = "▐"
local FULL = "█"
local SERIES_GROUPS = 8
local MIN_DIGITS, USUAL_DIGITS, EXACT_DIGITS, MIN_DECIMALS = 3, 6, 17, 2
local LABEL_SHARE = 0.4

local function finite(v)
  return type(v) == "number" and v == v and v < math.huge and v > -math.huge
end

local function text(v)
  return type(v) == "string" and not v:find("[%z\r\n]")
end

function M.exact_number(v)
  local short = tostring(v)
  return tonumber(short) == v and short or string.format("%.17g", v)
end

local function dwidth(s)
  return vim.fn.strdisplaywidth(s)
end

local function pad_right(s, w)
  return s .. string.rep(" ", math.max(0, w - dwidth(s)))
end

local function pad_left(s, w)
  return string.rep(" ", math.max(0, w - dwidth(s))) .. s
end

local function take(characters, first, step, room)
  local last = first - step
  while characters[last + step] and dwidth(characters[last + step]) <= room do
    last = last + step
    room = room - dwidth(characters[last])
  end
  return last
end

local function cut_middle(characters, difference, limit, mark)
  local markw = dwidth(mark)
  local room = limit - markw
  local through = dwidth(table.concat(characters, "", 1, difference))
  local name = table.concat(characters):match("[^/]*$")
  local tail = #name < #table.concat(characters) and dwidth(name) or math.floor(room / 3)
  local shortest = markw + dwidth(characters[difference])
  local from_start = through <= math.max(shortest, room - tail)
  tail = math.min(math.max(tail, math.floor(room / 2)), room - (from_start and through or shortest))
  local start = from_start and 1 or difference
  local finish = take(characters, start, 1, room - tail - (from_start and 0 or markw))
  local resume = math.max(finish + 1, take(characters, #characters, -1, tail))
  return (from_start and "" or mark) .. table.concat(characters, "", start, finish)
    .. (resume > finish + 1 and mark or "") .. table.concat(characters, "", resume)
end

local function first_difference(group)
  local position = 1
  while true do
    local character = group[1].characters[position]
    for _, item in ipairs(group) do
      if item.characters[position] ~= character then return position end
    end
    position = position + 1
  end
end

local function by_text(items)
  local groups, order = {}, {}
  for _, item in ipairs(items) do
    if not groups[item.text] then
      groups[item.text] = {}
      order[#order + 1] = item.text
    end
    table.insert(groups[item.text], item)
  end
  return vim.tbl_map(function(text) return groups[text] end, order)
end

local function cut_start(characters, limit, mark)
  return mark .. table.concat(characters, "", take(characters, #characters, -1, limit - dwidth(mark)))
end

local function numbered(item, number, limit, mark)
  local suffix = " #" .. number
  local room = limit - dwidth(suffix)
  if room <= dwidth(mark) then return "#" .. number end
  return cut_start(item.characters, room, mark) .. suffix
end

local function cut_equal(items, limit, mark)
  for _, group in ipairs(by_text(items)) do
    if #group > 1 then
      local difference = first_difference(group)
      for _, item in ipairs(group) do
        if not item.whole and item.characters[difference] then
          local text = cut_middle(item.characters, difference, limit, mark)
          if dwidth(text) <= limit then item.text = text end
        end
      end
    end
  end
end

local function separate(items, limit, mark)
  cut_equal(items, limit, mark)
  cut_equal(items, limit, mark)
  local used, equal = {}, {}
  for _, group in ipairs(by_text(items)) do
    for _, item in ipairs(group) do
      if #group == 1 or item.whole then used[item.text] = true else equal[#equal + 1] = item end
    end
  end
  for _, item in ipairs(equal) do
    local number = item.position
    item.text = numbered(item, number, limit, mark)
    while used[item.text] do
      number = number + items.count
      item.text = numbered(item, number, limit, mark)
    end
  end
end

function M.fit_labels(labels, width, indent, mark)
  indent, mark = indent or 0, mark or "…"
  local limit = math.floor(width * LABEL_SHARE) - indent
  local items, seen = { count = #labels }, {}
  for position, label in ipairs(labels) do
    if not seen[label] then
      local whole = dwidth(label) <= limit
      local characters = vim.fn.split(label, "\\zs")
      seen[label] = { characters = characters, position = position, whole = whole,
        text = whole and label or cut_start(characters, limit, mark) }
      items[#items + 1] = seen[label]
    end
  end
  separate(items, limit, mark)
  return vim.tbl_map(function(label) return string.rep(" ", indent) .. seen[label].text end, labels)
end

local function round(x)
  return math.floor(x + 0.5)
end

function M.series_group(i)
  return "StrapsChartSeries" .. ((i - 1) % SERIES_GROUPS + 1)
end

function M.format_number(n, digits)
  if n ~= n then return "nan" end
  if n == math.huge then return "inf" end
  if n == -math.huge then return "-inf" end
  if n == math.floor(n) and math.abs(n) < 1e15 then return string.format("%d", n) end
  digits = digits or MIN_DIGITS
  local magnitude = math.abs(n)
  if magnitude < 1e-4 or magnitude >= 1e15 then return string.format("%." .. digits .. "g", n) end
  local exponent = math.floor(math.log10(magnitude))
  local decimals = math.max(MIN_DECIMALS, digits - 1 - exponent)
  local s = string.format("%." .. decimals .. "f", n):gsub("0+$", ""):gsub("%.$", "")
  return s
end

function M.significant_digits(values)
  local function distinct(digits)
    local two_decimals, separate = {}, true
    for _, value in ipairs(values) do
      local text, rounded = M.format_number(value, digits), tonumber(string.format("%.2f", value))
      separate = separate and (two_decimals[text] or rounded) == rounded
      two_decimals[text] = rounded
    end
    return vim.tbl_count(two_decimals), separate
  end
  local usual = distinct(USUAL_DIGITS)
  for digits = MIN_DIGITS, EXACT_DIGITS - 1 do
    local count, separate = distinct(digits)
    if separate and count >= usual then return digits end
  end
  return EXACT_DIGITS
end

function M.with_unit(n, unit, digits)
  local s = M.format_number(n, digits)
  if type(unit) ~= "string" or unit == "" then return s end
  if unit:match("^%a") then return s .. " " .. unit end
  return s .. unit
end

local function clamp_int(v, lo, hi, default)
  if type(v) ~= "number" or v ~= v then return default end
  return math.max(lo, math.min(hi, math.floor(v)))
end

local function extremes(series)
  local lo, hi = math.huge, -math.huge
  for _, s in ipairs(series) do
    for _, v in ipairs(s.values) do
      if v < lo then lo = v end
      if v > hi then hi = v end
    end
  end
  return lo, hi
end

local function row_totals(series, n)
  local totals = {}
  for i = 1, n do
    local sum = 0
    for _, ser in ipairs(series) do sum = sum + ser.values[i] end
    totals[i] = sum
  end
  return totals
end

local function sorted_order(values, dir)
  local order = {}
  for i = 1, #values do order[i] = i end
  table.sort(order, function(a, b)
    if values[a] == values[b] then return a < b end
    if dir == "asc" then return values[a] < values[b] end
    return values[a] > values[b]
  end)
  return order
end

local function apply_order(spec, order)
  local labels = {}
  for i, idx in ipairs(order) do labels[i] = spec.labels[idx] end
  spec.labels = labels
  for _, s in ipairs(spec.series) do
    local values = {}
    for i, idx in ipairs(order) do values[i] = s.values[idx] end
    s.values = values
    if s.original then
      local original = {}
      for i, idx in ipairs(order) do original[i] = s.original[idx] end
      s.original = original
    end
  end
end

local function normalize(input, config)
  config = config or {}
  local max_bars = config.max_bars or 60
  if type(input) ~= "table" then return nil, "input must be an object" end
  local kind = input.kind
  if type(kind) ~= "string" or not KIND_SET[kind] then
    return nil, ("kind must be one of %s (got %s)"):format(table.concat(M.KINDS, ", "), tostring(kind))
  end
  for _, key in ipairs({ "title", "unit", "x_unit" }) do
    if input[key] ~= nil and not text(input[key]) then return nil, key .. " must be single-line text" end
  end
  if kind ~= "timeline" and (type(input.series) ~= "table" or not vim.islist(input.series) or #input.series == 0) then
    return nil, "series must be a non-empty array of { name, values }"
  end
  if kind == "timeline" and input.series ~= nil then return nil, "timeline takes spans instead of series" end
  if kind ~= "timeline" and input.spans ~= nil then return nil, "spans are only used by timeline" end
  local series, numeric_x, ordinal_x = {}, false, false
  for i, s in ipairs(input.series or {}) do
    if type(s) ~= "table" or type(s.values) ~= "table" or not vim.islist(s.values) then
      return nil, ("series[%d] must be an object with a values array"):format(i)
    end
    if s.name ~= nil and not text(s.name) then return nil, ("series[%d].name must be single-line text"):format(i) end
    if s.unit ~= nil and (input.small_multiples ~= true or not text(s.unit)) then
      return nil, ("series[%d].unit must be single-line text and is only used by small_multiples"):format(i)
    end
    local values = {}
    for j, v in ipairs(s.values) do
      if not finite(v) then return nil, ("series[%d].values[%d] is %s, expected a finite number"):format(i, j, vim.inspect(v)) end
      values[j] = v
    end
    local ser = { name = s.name and s.name ~= "" and s.name or ("series " .. i), values = values, unit = s.unit }
    if s.x ~= nil or kind == "scatter" then
      if not CARTESIAN[kind] then return nil, "x arrays are only used by line, scatter and stairs" end
      if type(s.x) ~= "table" or not vim.islist(s.x) or #s.x ~= #values then
        return nil, ("series[%d] needs an x array as long as values%s"):format(i,
          kind == "scatter" and " (scatter plots x against values)" or "")
      end
      if #s.x == 0 then return nil, ("series[%d] has no points"):format(i) end
      ser.x = {}
      for j, v in ipairs(s.x) do
        if not finite(v) then return nil, ("series[%d].x[%d] is %s, expected a finite number"):format(i, j, vim.inspect(v)) end
        if kind == "stairs" and j > 1 and v < s.x[j - 1] then return nil, "stairs requires nondecreasing x" end
        ser.x[j] = v
      end
      numeric_x = true
    else
      ordinal_x = true
    end
    series[i] = ser
  end
  if numeric_x and ordinal_x then return nil, "provide x arrays for every series or none" end
  local spec = {
    kind = kind, series = series, numeric_x = numeric_x,
    title = input.title ~= "" and input.title or nil,
    unit = input.unit ~= "" and input.unit or nil,
    x_unit = input.x_unit ~= "" and input.x_unit or nil,
    width = clamp_int(input.width, 20, config.max_width or 100, config.max_width or 100),
    height = clamp_int(input.height, 1, 40, config.height or 8),
    split = (input.split == "vertical" or input.split == "horizontal") and input.split or nil,
    width_given = type(input.width) == "number" and input.width == input.width,
    notes = {},
    report = {},
  }
  for _, key in ipairs({ "width", "height" }) do
    local v = input[key]
    if type(v) == "number" and v == v and math.floor(v) ~= spec[key] then
      spec.notes[#spec.notes + 1] = ("%s clamped to %d"):format(key, spec[key])
    end
  end
  if input.split ~= nil and spec.split == nil then return nil, 'split must be "vertical" or "horizontal"' end
  local sort = input.sort
  if sort ~= nil and sort ~= "none" and sort ~= "asc" and sort ~= "desc" then
    return nil, 'sort must be "none", "asc" or "desc"'
  end
  local sorted = sort == "asc" or sort == "desc"
  if sorted and (numeric_x or kind == "stairs" or EXTRA[kind] or kind == "histogram") then
    return nil, "sort is not supported for this chart"
  end
  if input.small_multiples ~= nil and type(input.small_multiples) ~= "boolean" then return nil, "small_multiples must be boolean" end
  if input.small_multiples then
    if numeric_x or EXTRA[kind] or kind == "diverging" or kind == "histogram" or #series < 2 or #series > 12 then
      return nil, "small_multiples needs 2 to 12 categorical series of a supported kind"
    end
    spec.small_multiples = true
  end
  local function validate_axes()
    local ok, err = require("straps_chartifier.cartesian").validate(spec, input)
    if not ok then return nil, err end
    return spec
  end
  local derive = require("straps_chartifier.derive")
  local function derived()
    local ok, err = derive.transform(spec, input)
    if not ok then return nil, err end
    return true
  end
  if EXTRA[kind] or kind == "histogram" then
    local ok, err = derived()
    if not ok then return nil, err end
  end
  if EXTRA[kind] then
    local ok, err = validate_axes()
    if not ok then return nil, err end
    return require("straps_chartifier.extra").normalize(spec, input, config)
  end
  if kind == "histogram" then
    if #series > 1 then return nil, "histogram takes exactly one series of raw samples" end
    if #series[1].values == 0 then return nil, "histogram needs at least one sample" end
    spec.bins = clamp_int(input.bins, 1, max_bars, math.min(10, max_bars))
    return validate_axes()
  end
  if numeric_x and (input.labels == nil or kind == "scatter") then
    local ok, err = derived()
    if not ok then return nil, err end
    return validate_axes()
  end
  if type(input.labels) ~= "table" or not vim.islist(input.labels) or #input.labels == 0 then
    return nil, "labels must be a non-empty array of strings, one per data point"
  end
  if #input.labels > max_bars then
    return nil, ("%d labels exceed max_bars=%d; aggregate the data or raise max_bars"):format(#input.labels, max_bars)
  end
  local labels = {}
  for i, label in ipairs(input.labels) do
    if type(label) ~= "string" then return nil, ("labels[%d] is %s, expected a string"):format(i, type(label)) end
    if not text(label) then return nil, ("labels[%d] must be single-line text"):format(i) end
    labels[i] = label
  end
  spec.labels = labels
  for i, s in ipairs(series) do
    if #s.values ~= #labels then
      return nil, ("series[%d] has %d values but there are %d labels"):format(i, #s.values, #labels)
    end
  end
  local ok, err = derived()
  if not ok then return nil, err end
  labels, series = spec.labels, spec.series
  if kind == "bar" or kind == "stacked" or kind == "column" or kind == "stacked_column" then
    local lo = extremes(series)
    if lo < 0 then
      return nil, ("%s charts take values >= 0 (found %s); use diverging, line or sparkline for negative data")
        :format(kind, M.format_number(lo))
    end
  end
  if kind == "diverging" and #series > 1 then return nil, "diverging takes exactly one series; pass the delta per label" end
  if sorted then
    local stacked = kind == "stacked" or kind == "stacked_column"
    local key = stacked and row_totals(series, #labels) or series[1].values
    apply_order(spec, sorted_order(key, sort))
  end
  return validate_axes()
end

function M.normalize(input, config)
  local spec, err = normalize(input, config)
  if not spec then return nil, err end
  return require("straps_chartifier.derive").finish(spec, input)
end

local function new_output()
  return { lines = {}, spans = {}, regions = {} }
end

local function add_line(out, line, spans)
  out.lines[#out.lines + 1] = line
  local row = #out.lines - 1
  for _, sp in ipairs(spans or {}) do
    out.spans[#out.spans + 1] = { row = row, col_start = sp[1], col_end = sp[2], group = sp[3] }
  end
end

local function region(out, first, last, label, text_value)
  if last > first then
    out.regions[#out.regions + 1] = { row = #out.lines - 1, col_start = first, col_end = last, label = label, text = text_value }
  end
end

local function datum(out, first, last, label, series, value, unit, original)
  local value_text = M.exact_number(value)
  if unit then value_text = value_text .. (unit:match("^%a") and " " or "") .. unit end
  if original then value_text = value_text .. " (" .. original .. ")" end
  region(out, first, last, label, label .. " · " .. series .. ": " .. value_text)
end

local function add_legend(out, series)
  if #series < 2 then return end
  local parts, spans, col = {}, {}, 0
  for i, s in ipairs(series) do
    local piece = "■ " .. s.name
    if i > 1 then
      parts[#parts + 1] = "  "
      col = col + 2
    end
    spans[#spans + 1] = { col, col + #"■", M.series_group(i) }
    parts[#parts + 1] = piece
    col = col + #piece
  end
  add_line(out, table.concat(parts), spans)
end

local function add_title(out, spec)
  if spec.title then
    add_line(out, spec.title, { { 0, #spec.title, "StrapsChartTitle" } })
  end
end

local function hbar(value, max, barw)
  if max <= 0 or value <= 0 then return "", 0 end
  local eighths = round(value / max * barw * 8)
  if eighths == 0 then eighths = 1 end
  local full, rem = math.floor(eighths / 8), eighths % 8
  local bar = FULL:rep(full) .. (rem > 0 and LEFT[rem] or "")
  return bar, full + (rem > 0 and 1 or 0)
end

local function original(ser, i)
  return ser.original and ser.original[i]
end

local function render_bar(out, spec)
  local series, labels, unit = spec.series, spec.labels, spec.unit
  local _, max = extremes(series)
  local rows = {}
  local shown = spec.bin_labels or M.fit_labels(labels, spec.width)
  if #series == 1 then
    for i, label in ipairs(labels) do
      rows[#rows + 1] = { label = shown[i], value = series[1].values[i], series = 1, category = label, index = i }
    end
  else
    local names = M.fit_labels(vim.tbl_map(function(ser) return ser.name end, series), spec.width, 2)
    for i, label in ipairs(labels) do
      rows[#rows + 1] = { label = shown[i], category = label }
      for s, ser in ipairs(series) do
        rows[#rows + 1] = { label = names[s], value = ser.values[i], series = s, category = label, index = i }
      end
    end
  end
  local printed = {}
  for _, r in ipairs(rows) do printed[#printed + 1] = r.value end
  local digits = M.significant_digits(printed)
  local labelw, valuew = 0, 0
  for _, r in ipairs(rows) do
    labelw = math.max(labelw, dwidth(r.label))
    if r.value then
      r.text = M.with_unit(r.value, unit, digits)
      valuew = math.max(valuew, dwidth(r.text))
    end
  end
  local barw = math.max(1, spec.width - labelw - 3 - valuew)
  for _, r in ipairs(rows) do
    if not r.value then
      add_line(out, r.label)
      region(out, 0, #r.label, r.category, r.category)
    else
      local bar, cells = hbar(r.value, max, barw)
      local prefix = pad_right(r.label, labelw) .. " │"
      local line = prefix .. bar .. string.rep(" ", barw - cells) .. " " .. r.text
      local spans = {}
      if #bar > 0 then spans[1] = { #prefix, #prefix + #bar, M.series_group(r.series) } end
      add_line(out, line, spans)
      datum(out, 0, #line, r.category, series[r.series].name, r.value, unit, original(series[r.series], r.index))
    end
  end
  add_legend(out, series)
  return out
end

local function render_stacked(out, spec)
  local series, labels, unit = spec.series, spec.labels, spec.unit
  local totals = row_totals(series, #labels)
  local digits = M.significant_digits(totals)
  local max, labelw, valuew = 0, 0, 0
  local texts, shown = {}, M.fit_labels(labels, spec.width)
  for i, label in ipairs(labels) do
    max = math.max(max, totals[i])
    labelw = math.max(labelw, dwidth(shown[i]))
    texts[i] = M.with_unit(totals[i], unit, digits)
    valuew = math.max(valuew, dwidth(texts[i]))
  end
  local barw = math.max(1, spec.width - labelw - 3 - valuew)
  for i, label in ipairs(labels) do
    local prefix = pad_right(shown[i], labelw) .. " │"
    local parts, spans, col, cells, cum = { prefix }, {}, #prefix, 0, 0
    local total_eighths = max > 0 and round(totals[i] / max * barw * 8) or 0
    local last, segments = 0, {}
    for s = #series, 1, -1 do
      if series[s].values[i] > 0 then
        last = s
        break
      end
    end
    for s, ser in ipairs(series) do
      local v = ser.values[i]
      if v > 0 then
        cum = cum + v
        local edge = s == last and math.floor(total_eighths / 8) or round(cum / max * barw)
        local full = math.max(0, edge - cells)
        local segment, seg_cells = FULL:rep(full), full
        if s == last then
          local rem = total_eighths % 8
          if rem == 0 and total_eighths == 0 then rem = 1 end
          if rem > 0 then
            segment, seg_cells = segment .. LEFT[rem], seg_cells + 1
          end
        end
        if seg_cells > 0 then
          spans[#spans + 1] = { col, col + #segment, M.series_group(s) }
          segments[#segments + 1] = { col, col + #segment, s }
          parts[#parts + 1] = segment
          col = col + #segment
          cells = cells + seg_cells
        end
      end
    end
    parts[#parts + 1] = string.rep(" ", math.max(0, barw - cells)) .. " " .. texts[i]
    local line = table.concat(parts)
    add_line(out, line, spans)
    for _, seg in ipairs(segments) do
      local ser = series[seg[3]]
      datum(out, seg[1], seg[2], label, ser.name, ser.values[i], unit, original(ser, i))
    end
    datum(out, 0, #prefix, label, "total", totals[i], unit)
    datum(out, #line - #texts[i], #line, label, "total", totals[i], unit)
  end
  add_legend(out, series)
  return out
end

local function render_diverging(out, spec)
  local values, labels, unit = spec.series[1].values, spec.labels, spec.unit
  local lo, hi = extremes(spec.series)
  local neg, pos = math.max(0, -lo), math.max(0, hi)
  local digits = M.significant_digits(values)
  local labelw, valuew = 0, 0
  local texts, shown = {}, M.fit_labels(labels, spec.width)
  for i, label in ipairs(labels) do
    labelw = math.max(labelw, dwidth(shown[i]))
    local v = values[i]
    texts[i] = (v > 0 and "+" or "") .. M.with_unit(v, unit, digits)
    valuew = math.max(valuew, dwidth(texts[i]))
  end
  local barw = math.max(2, spec.width - labelw - 3 - valuew)
  local span_total = neg + pos
  local leftw = span_total > 0 and round(neg / span_total * barw) or 0
  if neg > 0 and leftw == 0 then leftw = 1 end
  if pos > 0 and leftw == barw then leftw = barw - 1 end
  local rightw = barw - leftw
  for i, label in ipairs(labels) do
    local v = values[i]
    local prefix = pad_right(shown[i], labelw) .. " "
    local left, right, spans = "", "", {}
    local lcells, rcells = 0, 0
    if v < 0 and leftw > 0 then
      local eighths = round(-v / neg * leftw * 8)
      if eighths == 0 then eighths = 1 end
      local full, rem = math.floor(eighths / 8), eighths % 8
      left = (rem > 0 and HALF_RIGHT or "") .. FULL:rep(full)
      lcells = full + (rem > 0 and 1 or 0)
    elseif v > 0 and rightw > 0 then
      local eighths = round(v / pos * rightw * 8)
      if eighths == 0 then eighths = 1 end
      local full, rem = math.floor(eighths / 8), eighths % 8
      right = FULL:rep(full) .. (rem > 0 and LEFT[rem] or "")
      rcells = full + (rem > 0 and 1 or 0)
    end
    local lpad = string.rep(" ", leftw - lcells)
    local line_left = prefix .. lpad
    if #left > 0 then spans[#spans + 1] = { #line_left, #line_left + #left, "StrapsChartNegative" } end
    local axis_at = #line_left + #left
    local line = line_left .. left .. "│" .. right .. string.rep(" ", rightw - rcells) .. " " .. texts[i]
    spans[#spans + 1] = { axis_at, axis_at + #"│", "StrapsChartAxis" }
    if #right > 0 then spans[#spans + 1] = { axis_at + #"│", axis_at + #"│" + #right, "StrapsChartPositive" } end
    add_line(out, line, spans)
    datum(out, 0, #line, label, spec.series[1].name, v, unit, original(spec.series[1], i))
  end
  return out
end

local function column_cell(eighths, k)
  if eighths >= (k + 1) * 8 then return FULL end
  if eighths > k * 8 then return LOWER[eighths - k * 8] end
  return nil
end

local function label_row(out, gutter, positions, width_cells, labels)
  local segments, cursor = {}, 0
  for i, label in ipairs(labels) do
    local x, lw = positions[i], dwidth(label)
    if x + lw > width_cells then x = width_cells - lw end
    if x >= cursor then
      segments[#segments + 1] = string.rep(" ", x - cursor) .. label
      cursor = x + lw
    end
  end
  if #segments > 0 then
    add_line(out, string.rep(" ", gutter + 1) .. table.concat(segments))
  end
end

local function stacked_cell(bounds, k)
  local top = bounds[#bounds].hi
  if top <= k * 8 then return nil, nil end
  local cell = top >= (k + 1) * 8 and FULL or LOWER[top - k * 8]
  local mid = (k * 8 + math.min(top, (k + 1) * 8)) / 2
  for s = 1, #bounds do
    local b = bounds[s]
    if b.hi > b.lo and mid <= b.hi then return cell, s end
  end
  return cell, #bounds
end

local function render_column(out, spec)
  local series, labels, unit, height = spec.series, spec.labels, spec.unit, spec.height
  local stacked = spec.kind == "stacked_column"
  local nseries, nlabels = #series, #labels
  local max
  local totals
  if stacked then
    totals = row_totals(series, nlabels)
    max = 0
    for _, t in ipairs(totals) do max = math.max(max, t) end
  else
    local _
    _, max = extremes(series)
  end
  local top = M.with_unit(max, unit)
  local gutter = math.max(dwidth(top), 1)
  local avail = spec.width - gutter - 1
  local maxlabel = 0
  for _, l in ipairs(labels) do maxlabel = math.max(maxlabel, dwidth(l)) end
  local per_label = stacked and 1 or nseries
  local cw = per_label == 1 and math.max(2, math.min(7, maxlabel)) or 1
  while (per_label * cw + 1) * nlabels > avail and cw > 1 do cw = cw - 1 end
  local gw = per_label * cw + 1
  if gw * nlabels > avail then
    return nil, ("%d labels x %d series do not fit in width %d; raise width or reduce the data")
      :format(nlabels, nseries, spec.width)
  end
  local eighths, bounds = {}, {}
  if stacked then
    for i = 1, nlabels do
      bounds[i] = {}
      local cum = 0
      local total_e = max > 0 and round(totals[i] / max * height * 8) or 0
      if totals[i] > 0 and total_e == 0 then total_e = 1 end
      local last = 0
      for s = nseries, 1, -1 do
        if series[s].values[i] > 0 then
          last = s
          break
        end
      end
      local prev = 0
      for s, ser in ipairs(series) do
        local v = ser.values[i]
        local hi_e = prev
        if v > 0 then
          cum = cum + v
          hi_e = s == last and total_e or round(cum / max * height * 8)
        end
        bounds[i][s] = { lo = prev, hi = hi_e }
        prev = hi_e
      end
    end
  else
    for s, ser in ipairs(series) do
      eighths[s] = {}
      for i, v in ipairs(ser.values) do
        local e = max > 0 and round(v / max * height * 8) or 0
        if v > 0 and e == 0 then e = 1 end
        eighths[s][i] = e
      end
    end
  end
  for k = height - 1, 0, -1 do
    local gutter_text = k == height - 1 and top or (k == 0 and "0" or "")
    local prefix = pad_left(gutter_text, gutter) .. "│"
    local parts, spans, col = { prefix }, {}, #prefix
    local points = {}
    for i = 1, nlabels do
      if stacked then
        local cell, owner = stacked_cell(bounds[i], k)
        local text = (cell or " "):rep(cw)
        if cell then
          spans[#spans + 1] = { col, col + #text, M.series_group(owner) }
          for s, bound in ipairs(bounds[i]) do
            if bound.hi > math.max(bound.lo, k * 8) and bound.lo < (k + 1) * 8 then
              points[#points + 1] = { col, col + #text, labels[i], series[s].name, series[s].values[i],
                original(series[s], i) }
            end
          end
        end
        parts[#parts + 1] = text
        col = col + #text
      else
        for s = 1, nseries do
          local cell = column_cell(eighths[s][i], k)
          local text = (cell or " "):rep(cw)
          if cell or k == 0 then
            points[#points + 1] = { col, col + #text, labels[i], series[s].name, series[s].values[i], original(series[s], i) }
          end
          if cell then spans[#spans + 1] = { col, col + #text, M.series_group(s) } end
          parts[#parts + 1] = text
          col = col + #text
        end
      end
      parts[#parts + 1] = " "
      col = col + 1
    end
    add_line(out, table.concat(parts), spans)
    for _, p in ipairs(points) do datum(out, p[1], p[2], p[3], p[4], p[5], unit, p[6]) end
  end
  local axis = string.rep(" ", gutter) .. "└" .. string.rep("─", gw * nlabels)
  add_line(out, axis, { { gutter, #axis, "StrapsChartAxis" } })
  local fits = true
  for _, l in ipairs(labels) do
    if dwidth(l) > gw - 1 then fits = false end
  end
  local positions = {}
  for i = 1, nlabels do positions[i] = (i - 1) * gw end
  if fits then
    label_row(out, gutter, positions, gw * nlabels, labels)
  else
    local numbers = {}
    for i = 1, nlabels do numbers[i] = tostring(i) end
    label_row(out, gutter, positions, gw * nlabels, numbers)
    local numw = #tostring(nlabels)
    for i, l in ipairs(labels) do
      local prefix = pad_left(tostring(i), numw) .. "  "
      add_line(out, prefix .. l)
      region(out, #prefix, #prefix + #l, l, l)
    end
  end
  add_legend(out, series)
  return out
end

local function render_sparkline(out, spec)
  local series, unit = spec.series, spec.unit
  local names = M.fit_labels(vim.tbl_map(function(s) return s.name end, series), spec.width)
  local namew, ends = 0, {}
  for i, s in ipairs(series) do
    namew = math.max(namew, dwidth(names[i]))
    vim.list_extend(ends, { extremes({ s }) })
  end
  local digits = M.significant_digits(ends)
  for i, s in ipairs(series) do
    local lo, hi = extremes({ s })
    local chars = {}
    for j, v in ipairs(s.values) do
      local level = lo == hi and 4 or round((v - lo) / (hi - lo) * 7) + 1
      chars[j] = LOWER[level]
    end
    local spark = table.concat(chars)
    local prefix = pad_right(names[i], namew) .. " "
    local line = prefix .. spark .. " " .. M.with_unit(lo, unit, digits) .. ".." .. M.with_unit(hi, unit, digits)
    add_line(out, line, { { #prefix, #prefix + #spark, M.series_group(i) } })
    local col = #prefix
    for j, ch in ipairs(chars) do
      datum(out, col, col + #ch, spec.labels[j], s.name, s.values[j], unit, original(s, j))
      col = col + #ch
    end
  end
  return out
end

function M.histogram_bins(values, bins, unit)
  local lo, hi = extremes({ { values = values } })
  local function exact_label(v)
    local n = M.exact_number(v)
    return unit and unit ~= "" and n .. (unit:match("^%a") and " " or "") .. unit or n
  end
  if lo == hi then
    return { M.with_unit(lo, unit) }, { #values }, { exact_label(lo) }
  end
  local counts, labels, exact_labels = {}, {}, {}
  local range = hi - lo
  local function edge(i)
    if i == 0 then return lo end
    if i == bins then return hi end
    local t = i / bins
    if range == math.huge then return (1 - t) * lo + t * hi end
    return lo + t * range
  end
  local edges = { [0] = lo }
  for b = 1, bins do
    edges[b] = edge(b)
    counts[b] = 0
    exact_labels[b] = exact_label(edges[b - 1]) .. ".." .. exact_label(edges[b])
  end
  local digits = M.significant_digits(vim.list_extend({ lo }, edges))
  for b = 1, bins do
    labels[b] = M.with_unit(edges[b - 1], unit, digits) .. ".." .. M.with_unit(edges[b], unit, digits)
  end
  for _, v in ipairs(values) do
    local first, last = 1, bins
    if v == lo then last = 1 end
    while first < last do
      local mid = math.floor((first + last) / 2)
      if v < edges[mid] then last = mid else first = mid + 1 end
    end
    counts[first] = counts[first] + 1
  end
  return labels, counts, exact_labels
end

local function render_histogram(out, spec)
  local shown, counts, labels = M.histogram_bins(spec.series[1].values, spec.bins, spec.unit)
  return render_bar(out, {
    labels = labels,
    bin_labels = shown,
    series = { { name = "count", values = counts } },
    width = spec.width,
  })
end

local helpers = {
  add_line = add_line, with_unit = M.with_unit, series_group = M.series_group, format_number = M.format_number,
  exact_number = M.exact_number, pad_left = pad_left, pad_right = pad_right, dwidth = dwidth, label_row = label_row,
  add_legend = add_legend, fit_labels = M.fit_labels, significant_digits = M.significant_digits,
}

local RENDERERS = {
  bar = render_bar,
  stacked = render_stacked,
  diverging = render_diverging,
  column = render_column,
  stacked_column = render_column,
  sparkline = render_sparkline,
  histogram = render_histogram,
}

local function draw(out, spec)
  add_title(out, spec)
  if spec.provenance then add_line(out, spec.provenance) end
  if CARTESIAN[spec.kind] then return require("straps_chartifier.cartesian").render(out, spec, helpers) end
  if EXTRA[spec.kind] then return require("straps_chartifier.extra").render(out, spec, helpers) end
  return RENDERERS[spec.kind](out, spec)
end

function M.render(spec)
  local out = new_output()
  if not spec.small_multiples then return draw(out, spec) end
  add_title(out, spec)
  if spec.provenance then add_line(out, spec.provenance) end
  for i, s in ipairs(spec.series) do
    if i > 1 or #out.lines > 0 then add_line(out, "") end
    local pane = vim.tbl_extend("force", spec, { series = { s }, title = s.name, unit = s.unit or spec.unit })
    pane.provenance = nil
    if pane.kind == "stacked" then pane.kind = "bar" end
    if pane.kind == "stacked_column" then pane.kind = "column" end
    local result, err = draw(out, pane)
    if not result then return nil, err end
  end
  return out
end

return M
