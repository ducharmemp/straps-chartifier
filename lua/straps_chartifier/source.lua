local M = {}
local SOURCE_KEYS = { path = true, bufnr = true, format = true, start_line = true, end_line = true,
  label = true, values = true, x = true }

local function array(t)
  return type(t) == "table" and vim.islist(t)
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
  if not array(s.values) or #s.values == 0 or #s.values > 100 then return nil, "source values must contain 1 to 100 column names" end
  if (input.kind == "histogram" or input.kind == "diverging") and #s.values ~= 1 then
    return nil, input.kind .. " source requires exactly one value column"
  end
  local seen = {}
  for _, name in ipairs(s.values) do
    if not column_name(name) then return nil, "invalid source value column" end
    if seen[name] then return nil, "source value columns must be unique" end
    seen[name] = true
  end
  local uses_x = input.kind == "scatter" or ((input.kind == "line" or input.kind == "stairs") and s.x ~= nil)
  local needs_label = input.kind ~= "histogram" and input.kind ~= "boxplot" and not uses_x
  if needs_label and not column_name(s.label) then return nil, "source label column is required" end
  if not needs_label and s.label ~= nil then return nil, "source label is only supported for categorical charts" end
  if uses_x and not column_name(s.x) then return nil, "source x column is required" end
  if s.x ~= nil and not uses_x then return nil, "source x is only supported for scatter, line, and stairs" end
  local rows, origin, columns = tabular.read(s)
  if not rows then return nil, origin end
  local mapped = { unpack(s.values) }
  if s.label ~= nil then mapped[#mapped + 1] = s.label end
  if s.x ~= nil then mapped[#mapped + 1] = s.x end
  for _, name in ipairs(mapped) do
    if not vim.tbl_contains(columns, name) then return nil, ("source has no column %s"):format(vim.inspect(name)) end
  end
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
