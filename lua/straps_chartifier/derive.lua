local stats = require("straps_chartifier.stats")

local M = {}

local TRANSFORMS = { cumulative = true, delta = true, index = true, percent_of_total = true, percent_of_label = true }
local ORDERED = { cumulative = true, delta = true, index = true }
local COMPARES = { difference = true, percent_change = true }
local KINDS = { bar = true, stacked = true, diverging = true, column = true, stacked_column = true, line = true,
  stairs = true, sparkline = true }

local function with_unit(v, unit)
  local s = stats.number(v)
  if not unit or unit == "" then return s end
  return s .. (unit:match("^%a") and " " or "") .. unit
end

local function exact_with_unit(v, unit)
  local s = tostring(v)
  if tonumber(s) ~= v then s = ("%.17g"):format(v) end
  if not unit or unit == "" then return s end
  return s .. (unit:match("^%a") and " " or "") .. unit
end

local function finite(v)
  return v == v and v < math.huge and v > -math.huge
end

local function point_name(spec, i)
  if spec.labels then return spec.labels[i] end
  local x = spec.series[1].x
  if x then return "x = " .. stats.number(x[i]) end
  return "point " .. i
end

local function drop_first(spec)
  if spec.labels then table.remove(spec.labels, 1) end
  for _, s in ipairs(spec.series) do
    table.remove(s.values, 1)
    if s.x then table.remove(s.x, 1) end
    if s.original then table.remove(s.original, 1) end
  end
end

local function apply_transform(spec, name)
  local unit = spec.unit
  for _, s in ipairs(spec.series) do
    s.original = {}
    for j, value in ipairs(s.values) do s.original[j] = exact_with_unit(value, s.unit or unit) end
  end
  if name == "percent_of_label" then
    if #spec.series < 2 or not spec.labels then return nil, "percent_of_label needs labels and two or more series" end
    for i, label in ipairs(spec.labels) do
      local total = 0
      for _, s in ipairs(spec.series) do total = total + s.values[i] end
      if total == 0 or not finite(total) then return nil, ("percent_of_label needs a nonzero finite total at label %s"):format(label) end
      for _, s in ipairs(spec.series) do s.values[i] = s.values[i] / total * 100 end
    end
  end
  for i, s in ipairs(spec.series) do
    local v = s.values
    if name == "cumulative" then
      for j = 2, #v do v[j] = v[j - 1] + v[j] end
    elseif name == "delta" then
      if #v < 2 then return nil, ("series[%d] needs two or more points for delta"):format(i) end
      for j = #v, 2, -1 do
        s.original[j] = ("from %s to %s"):format(s.original[j - 1], s.original[j])
        v[j] = v[j] - v[j - 1]
      end
    elseif name == "index" then
      if v[1] <= 0 then return nil, ("series[%d].values[1] must be positive for transform index"):format(i) end
      local base = v[1]
      for j = 1, #v do v[j] = v[j] / base * 100 end
    elseif name == "percent_of_total" then
      local total = stats.sum(v)
      if total == 0 or not finite(total) then
        return nil, ("series[%d] sums to 0 or overflows, so percent_of_total is undefined"):format(i)
      end
      for j = 1, #v do v[j] = v[j] / total * 100 end
    end
  end
  if name == "delta" then drop_first(spec) end
  for _, s in ipairs(spec.series) do
    if name == "index" then s.unit = nil elseif name:match("^percent") then s.unit = s.unit and "%" end
  end
  if name == "index" then spec.unit = nil elseif name:match("^percent") then spec.unit = "%" end
  spec.report[#spec.report + 1] = "transform " .. name
  return true
end

local function apply_compare(spec, name)
  if #spec.series ~= 2 then return nil, "compare needs exactly two series: before, then after" end
  local before, after = spec.series[1], spec.series[2]
  if (before.x == nil) ~= (after.x == nil) or (before.x and not vim.deep_equal(before.x, after.x)) then
    return nil, "compare needs both series to share the same x values"
  end
  if #before.values ~= #after.values then return nil, "compare needs both series to have the same length" end
  local values, original = {}, {}
  for i = 1, #before.values do
    local b, a = before.values[i], after.values[i]
    if name == "percent_change" then
      if b == 0 then return nil, ("percent_change needs a nonzero before value at %s"):format(point_name(spec, i)) end
      values[i] = (a - b) / math.abs(b) * 100
    else
      values[i] = a - b
    end
    original[i] = ("%s %s, %s %s"):format(before.name, exact_with_unit(b, spec.unit), after.name, exact_with_unit(a, spec.unit))
  end
  local ser = { values = values, x = before.x, original = original }
  if name == "percent_change" then
    ser.name = after.name .. " vs " .. before.name
    spec.unit = "%"
  else
    ser.name = after.name .. " − " .. before.name
  end
  spec.series = { ser }
  local hi, lo = 1, 1
  for i, v in ipairs(values) do
    if v > values[hi] then hi = i end
    if v < values[lo] then lo = i end
  end
  local function signed(v)
    local s = with_unit(v, spec.unit)
    return v > 0 and "+" .. s or s
  end
  spec.report[#spec.report + 1] = ("compare %s: largest %s (%s), smallest %s (%s)"):format(name,
    signed(values[hi]), point_name(spec, hi), signed(values[lo]), point_name(spec, lo))
  return true
end

function M.transform(spec, input)
  local transform, compare = input.transform, input.compare
  if transform == nil and compare == nil then return true end
  if transform ~= nil and (type(transform) ~= "string" or not TRANSFORMS[transform]) then
    return nil, "transform must be cumulative, delta, index, percent_of_total or percent_of_label"
  end
  if compare ~= nil and (type(compare) ~= "string" or not COMPARES[compare]) then
    return nil, "compare must be difference or percent_change"
  end
  if transform ~= nil and compare ~= nil then return nil, "transform and compare cannot be combined" end
  local field = transform and "transform" or "compare"
  if not KINDS[spec.kind] then
    return nil, field .. " is only supported for bar, stacked, diverging, column, stacked_column, line, stairs and sparkline"
  end
  if transform and ORDERED[transform] and input.sort ~= nil and input.sort ~= "none" then
    return nil, transform .. " depends on input order and cannot be combined with sort"
  end
  if compare and spec.small_multiples then return nil, "compare cannot be combined with small_multiples" end
  local ok, err
  if transform then ok, err = apply_transform(spec, transform) else ok, err = apply_compare(spec, compare) end
  if not ok then return nil, err end
  for i, s in ipairs(spec.series) do
    for j, v in ipairs(s.values) do
      if not finite(v) then
        return nil, ("%s %s produces a non-finite value at series[%d] %s"):format(field, transform or compare, i,
          point_name(spec, j))
      end
    end
  end
  return true
end

local function stat_line(name, values, unit)
  local s = stats.summary(values)
  local parts = {}
  for _, key in ipairs({ "min", "max", "mean", "median", "p90", "p95", "p99", "sd", "sum" }) do
    parts[#parts + 1] = key .. "=" .. stats.number(s[key])
  end
  local text = ("stats %s: n=%d %s"):format(name, s.n, table.concat(parts, " "))
  if unit and unit ~= "" then text = text .. " (" .. unit .. ")" end
  return text
end

function M.finish(spec, input)
  if input.stats ~= nil and type(input.stats) ~= "boolean" then return nil, "stats must be a boolean" end
  if input.stats and spec.kind == "timeline" then return nil, "stats is not supported for timeline" end
  for _, s in ipairs(spec.series) do
    if s.fit then
      spec.report[#spec.report + 1] = M.describe_trend(s, spec)
    end
  end
  if spec.kind == "boxplot" then
    local extra = require("straps_chartifier.extra")
    for _, s in ipairs(spec.series) do
      local box = extra.box(s.values)
      spec.report[#spec.report + 1] = ("box %s: q1=%s median=%s q3=%s whiskers %s–%s outliers=%d"):format(s.name,
        stats.number(box.q1), stats.number(box.median), stats.number(box.q3), stats.number(box.low),
        stats.number(box.high), box.outliers)
    end
  end
  if input.stats then
    for _, s in ipairs(spec.series) do
      if #s.values > 0 then spec.report[#spec.report + 1] = stat_line(s.name, s.values, s.unit or spec.unit) end
    end
  end
  return spec
end

function M.describe_trend(s, spec)
  local fit = s.fit
  if fit.kind == "moving_average" then
    local last = fit.averages[#s.values]
    return ("trend %s: moving average window %d, last %s"):format(s.name, fit.window, with_unit(last, s.unit or spec.unit))
  end
  local text = ("trend %s: %s %s, R² = %s"):format(s.name, fit.kind, stats.describe(fit), stats.number(fit.r2))
  if fit.kind == "exponential" and fit.b ~= 0 then
    local per = spec.x_unit or "x"
    local growth = (math.exp(fit.b) - 1) * 100
    local word = fit.b > 0 and "doubling" or "halving"
    text = text .. (", growth %s%% per 1 %s, %s every %s %s"):format(stats.number(growth), per, word,
      stats.number(math.log(2) / math.abs(fit.b)), per)
  end
  return text
end

return M
