local M = {}
local SOURCE_KEYS = { path = true, bufnr = true, format = true, start_line = true, end_line = true,
  label = true, values = true, x = true, group_by = true, aggregate = true }
local AGGREGATES = { sum = true, mean = true, median = true, count = true, min = true, max = true, p90 = true, p95 = true,
  p99 = true }

local function array(t)
  return type(t) == "table" and vim.islist(t)
end

local function grouped_rows(input, s, rows, origin, values, tabular)
  local stats = require("straps_chartifier.stats")
  local order, groups = {}, {}
  for i, row in ipairs(rows) do
    local key = row[s.group_by]
    if type(key) == "number" then key = tabular.number_text(key) end
    if type(key) ~= "string" then return nil, ("row %d group_by column %s must be text or a number"):format(i, s.group_by) end
    local group = groups[key]
    if not group then
      group = { count = 0, columns = {} }
      for _, name in ipairs(values) do group.columns[name] = {} end
      groups[key], order[#order + 1] = group, key
    end
    group.count = group.count + 1
    for _, name in ipairs(values) do
      local value = tabular.number(row[name], type(row[name]) == "string")
      if not value then return nil, ("row %d column %s must be a finite number"):format(i, name) end
      local column = group.columns[name]
      column[#column + 1] = value
    end
  end
  local out = vim.deepcopy(input)
  out.source = nil
  out.series = {}
  if input.kind == "boxplot" then
    for i, key in ipairs(order) do out.series[i] = { name = key, values = groups[key].columns[values[1]] } end
    return out, ("%s (%d rows, %d groups)"):format(origin, #rows, #order)
  end
  out.labels = order
  if s.aggregate == "count" then
    out.series[1] = { name = "count", values = {} }
    for i, key in ipairs(order) do out.series[1].values[i] = groups[key].count end
  else
    for j, name in ipairs(values) do
      out.series[j] = { name = name, values = {} }
      for i, key in ipairs(order) do
        local value = stats.stat(s.aggregate, groups[key].columns[name])
        if value ~= value or value == math.huge or value == -math.huge then
          return nil, ("aggregate %s of column %s overflows in group %s"):format(s.aggregate, name, key)
        end
        out.series[j].values[i] = value
      end
    end
  end
  return out, ("%s (%d rows, %d groups, aggregate=%s)"):format(origin, #rows, #order, s.aggregate)
end

function M.resolve(input)
  if type(input) ~= "table" then return nil, "input must be an object" end
  if input.source == nil then return vim.deepcopy(input), nil end
  if input.labels ~= nil or input.series ~= nil then return nil, "source cannot be combined with labels or series" end
  if input.kind == "timeline" or input.spans ~= nil then return nil, "timeline uses spans instead of source" end
  if not vim.tbl_contains(require("straps_chartifier.render").KINDS, input.kind) then return nil, "invalid source chart kind" end
  local s = input.source
  if type(s) ~= "table" or (s.format ~= "csv" and s.format ~= "json") then return nil, "source format must be csv or json" end
  for key in pairs(s) do
    if not SOURCE_KEYS[key] then return nil, "source has unknown key " .. tostring(key) end
  end
  local has_tabular, tabular = pcall(require, "straps.tabular")
  if not has_tabular then
    package.loaded["straps.tabular"] = nil
    if tostring(tabular):find("module 'straps.tabular' not found", 1, true) then
      return nil, "source requires a straps revision with straps.tabular"
    end
    return nil, "cannot load straps.tabular: " .. tostring(tabular):match("^[^\n]*")
  end
  local number, column_name = tabular.number, tabular.column_name
  local valid, invalid = tabular.validate(s)
  if not valid then return nil, invalid end
  local grouped, aggregate = s.group_by ~= nil, s.aggregate
  if aggregate ~= nil and not AGGREGATES[aggregate] then
    return nil, "source aggregate must be sum, mean, median, count, min, max, p90, p95 or p99"
  end
  if aggregate ~= nil and not grouped then return nil, "source aggregate requires group_by" end
  local counting = aggregate == "count"
  if counting and s.values ~= nil then return nil, "source aggregate=count takes no values" end
  if not counting and (not array(s.values) or #s.values == 0 or #s.values > 100) then
    return nil, "source values must contain 1 to 100 column names"
  end
  local values = counting and {} or s.values
  if input.kind == "histogram" and #values ~= 1 then return nil, "histogram source requires exactly one value column" end
  if input.kind == "diverging" and not counting and #values ~= (input.compare ~= nil and 2 or 1) then
    return nil, input.compare ~= nil and "diverging source with compare requires exactly two value columns"
      or "diverging source requires exactly one value column"
  end
  local seen = {}
  for _, name in ipairs(values) do
    if not column_name(name) then return nil, "invalid source value column" end
    if seen[name] then return nil, "source value columns must be unique" end
    seen[name] = true
  end
  local uses_x = input.kind == "scatter" or ((input.kind == "line" or input.kind == "stairs") and s.x ~= nil)
  local needs_label = input.kind ~= "histogram" and input.kind ~= "boxplot" and not uses_x
  if grouped then
    if uses_x or input.kind == "histogram" then
      return nil, "source group_by is only supported for categorical charts and boxplot"
    end
    if not column_name(s.group_by) then return nil, "invalid source group_by column" end
    if s.label ~= nil then return nil, "source group_by replaces label; pass one of them" end
    if input.kind == "boxplot" then
      if aggregate ~= nil then return nil, "boxplot group_by takes no aggregate; each group becomes a series of samples" end
      if #values ~= 1 then return nil, "boxplot group_by requires exactly one value column" end
    elseif aggregate == nil then
      return nil, "source aggregate is required with group_by for " .. input.kind
    end
    needs_label = false
  end
  if needs_label and not column_name(s.label) then return nil, "source label column is required" end
  if not needs_label and s.label ~= nil then return nil, "source label is only supported for categorical charts" end
  if uses_x and not column_name(s.x) then return nil, "source x column is required" end
  if s.x ~= nil and not uses_x then return nil, "source x is only supported for scatter, line, and stairs" end
  local rows, origin, columns = tabular.read(s)
  if not rows then return nil, origin end
  local mapped = { unpack(values) }
  if s.label ~= nil then mapped[#mapped + 1] = s.label end
  if grouped then mapped[#mapped + 1] = s.group_by end
  if s.x ~= nil then mapped[#mapped + 1] = s.x end
  for _, name in ipairs(mapped) do
    if not vim.tbl_contains(columns, name) then return nil, ("source has no column %s"):format(vim.inspect(name)) end
  end
  if grouped then return grouped_rows(input, s, rows, origin, values, tabular) end
  local out = vim.deepcopy(input)
  out.source = nil
  out.series = {}
  if needs_label then out.labels = {} end
  for i, name in ipairs(s.values) do out.series[i] = { name = name, values = {} }; if uses_x then out.series[i].x = {} end end
  for i, row in ipairs(rows) do
    if needs_label then
      local label = row[s.label]
      if type(label) == "number" then label = tabular.number_text(label) end
      if type(label) ~= "string" then return nil, ("row %d label column %s must be text or a number"):format(i, s.label) end
      out.labels[i] = label
    end
    local x
    if uses_x then
      x = number(row[s.x], type(row[s.x]) == "string")
      if not x then return nil, ("row %d x column %s must be a finite number"):format(i, s.x) end
    end
    for j, name in ipairs(s.values) do
      local value = number(row[name], type(row[name]) == "string")
      if not value then return nil, ("row %d column %s must be a finite number"):format(i, name) end
      out.series[j].values[i] = value
      if x then out.series[j].x[i] = x end
    end
  end
  return out, ("%s (%d rows)"):format(origin, #rows)
end

return M
