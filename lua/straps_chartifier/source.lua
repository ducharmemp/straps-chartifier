local M = {}
local MAX_BYTES = 1024 * 1024
local MAX_ROWS = 10000
local TOO_LARGE = "source exceeds 1048576 bytes"
local TOO_MANY_ROWS = "source exceeds 10000 rows"
local SOURCE_KEYS = { path = true, bufnr = true, format = true, start_line = true, end_line = true,
  label = true, values = true, x = true }
local uv = vim.uv or vim.loop

local function array(t)
  return type(t) == "table" and vim.islist(t)
end

local function positive_integer(v)
  return type(v) == "number" and v >= 1 and v % 1 == 0
end

local function read_file(path, name)
  local st = uv.fs_stat(path)
  if not st or st.type ~= "file" then return nil, "source path must be a regular file" end
  local flags = bit.bor(uv.constants.O_RDONLY, uv.constants.O_NONBLOCK)
  local fd, err = uv.fs_open(path, flags, 0)
  if not fd then return nil, "cannot open source: " .. tostring(err) end
  local function read()
    local actual = uv.fs_fstat(fd)
    if not actual or actual.type ~= "file" then return nil, "source path must be a regular file" end
    if actual.size > MAX_BYTES then return nil, TOO_LARGE end
    local chunks, offset = {}, 0
    while true do
      local chunk, readerr = uv.fs_read(fd, math.min(65536, MAX_BYTES + 1 - offset), offset)
      if not chunk then return nil, "cannot read source: " .. tostring(readerr) end
      if chunk == "" then return table.concat(chunks), name end
      offset = offset + #chunk
      if offset > MAX_BYTES then return nil, TOO_LARGE end
      chunks[#chunks + 1] = chunk
    end
  end
  local data, origin = read()
  uv.fs_close(fd)
  return data, origin
end

local function read_source(s)
  local buf = s.bufnr
  local path = s.path and vim.fn.fnamemodify(s.path, ":p")
  if path then
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      local name = vim.api.nvim_buf_get_name(b)
      if name ~= "" and vim.fn.fnamemodify(name, ":p") == path and vim.api.nvim_buf_is_loaded(b) then buf = b; break end
    end
  elseif not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_buf_is_loaded(buf) then
    return nil, "source buffer must be loaded and valid"
  end
  if not buf then
    if s.start_line ~= nil or s.end_line ~= nil then return nil, "line range requires a loaded buffer" end
    return read_file(path, s.path)
  end
  local count = vim.api.nvim_buf_line_count(buf)
  local first, last = s.start_line or 1, s.end_line or count
  if last < first or last > count then return nil, "invalid source line range" end
  local size = vim.api.nvim_buf_get_offset(buf, last) - vim.api.nvim_buf_get_offset(buf, first - 1)
  local opts = vim.bo[buf]
  local ending = (last < count or opts.endofline) and "\n" or ""
  if last == count and not opts.endofline and opts.fixendofline and not opts.binary then size = size - 1 end
  if size > MAX_BYTES then return nil, TOO_LARGE end
  local lines = vim.api.nvim_buf_get_lines(buf, first - 1, last, true)
  local name = s.path or ("buffer " .. buf)
  return table.concat(lines, "\n") .. ending, name .. (":%d-%d"):format(first, last)
end

local function csv(text)
  local rows, row, field = {}, {}, {}
  local state, i = "start", 1
  local function push_field() row[#row + 1] = table.concat(field); field = {} end
  local function push_row() push_field(); rows[#rows + 1] = row; row = {} end
  while i <= #text do
    local c = text:sub(i, i)
    if state == "quoted" then
      if c == '"' then
        if text:sub(i + 1, i + 1) == '"' then field[#field + 1] = '"'; i = i + 1 else state = "closed" end
      else field[#field + 1] = c end
    elseif c == "," then
      push_field(); state = "start"
    elseif c == "\n" or c == "\r" then
      if c == "\r" then
        if text:sub(i + 1, i + 1) ~= "\n" then return nil, "invalid CSV line ending" end
        i = i + 1
      end
      push_row(); state = "start"
      if #rows > MAX_ROWS + 1 then return nil, TOO_MANY_ROWS end
    elseif c == '"' and state == "start" then
      state = "quoted"
    elseif c == '"' or state == "closed" then
      return nil, "invalid CSV quoting"
    else
      field[#field + 1] = c; state = "plain"
    end
    i = i + 1
  end
  if state == "quoted" then return nil, "unterminated CSV quote" end
  if state ~= "start" or #row > 0 or #field > 0 then push_row() end
  if #rows == 0 then return nil, "CSV needs a header" end
  if #rows > MAX_ROWS + 1 then return nil, TOO_MANY_ROWS end
  local headers = table.remove(rows, 1)
  local seen = {}
  for _, h in ipairs(headers) do
    if h == "" or seen[h] then return nil, "CSV headers must be non-empty and unique" end
    seen[h] = true
  end
  local objects = {}
  for irow, values in ipairs(rows) do
    if #values ~= #headers then return nil, ("CSV row %d has wrong field count"):format(irow + 1) end
    local obj = {}
    for j, h in ipairs(headers) do obj[h] = values[j] end
    objects[#objects + 1] = obj
  end
  return objects
end

local function decimal(token, json_number)
  local mantissa = token:match("^([^eE]+)[eE][+-]?%d+$") or token
  if json_number then
    local digits = mantissa:match("^%-?(%d+)$") or mantissa:match("^%-?(%d+)%.%d+$")
    return digits ~= nil and (#digits == 1 or digits:sub(1, 1) ~= "0")
  end
  return mantissa:match("^[+-]?%d+%.?%d*$") ~= nil or mantissa:match("^[+-]?%.%d+$") ~= nil
end

local function json(text)
  local ok, rows = pcall(vim.json.decode, text)
  if not ok or not array(rows) then return nil, "JSON must be an array of row objects" end
  if #rows > MAX_ROWS then return nil, TOO_MANY_ROWS end
  for _, row in ipairs(rows) do
    if type(row) ~= "table" or vim.islist(row) then return nil, "JSON rows must be objects" end
  end
  local i, stack = 1, {}
  while i <= #text do
    local c = text:sub(i, i)
    if c == '"' then
      local first = i
      i = i + 1
      while i <= #text and text:sub(i, i) ~= '"' do
        if text:byte(i) < 32 then return nil, "invalid control character in JSON string" end
        i = i + (text:sub(i, i) == "\\" and 2 or 1)
      end
      local after = text:match("^[ \t\r\n]*()", i + 1)
      if text:sub(after, after) == ":" then
        local key = vim.json.decode(text:sub(first, i))
        local keys = stack[#stack]
        if keys[key] then return nil, "duplicate JSON object key" end
        keys[key] = true
      end
      i = i + 1
    elseif c == "{" or c == "[" then
      stack[#stack + 1] = c == "{" and {} or false
      i = i + 1
    elseif c == "}" or c == "]" then
      stack[#stack] = nil
      i = i + 1
    elseif c:match("[,: \t\r\n]") then
      i = i + 1
    else
      local token = text:match("^[^%]%}, \t\r\n]+", i)
      if not token or (token ~= "true" and token ~= "false" and token ~= "null" and not decimal(token, true)) then
        return nil, "invalid JSON value"
      end
      i = i + #token
    end
  end
  return rows
end

local function number(v, is_csv)
  if is_csv and type(v) == "string" then
    v = v:match("^[ \t]*(.-)[ \t]*$")
    if not decimal(v, false) then return nil end
    v = tonumber(v)
  end
  if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return nil end
  return v
end

local function column_name(v)
  return type(v) == "string" and v ~= "" and not v:find("[%z\1-\31\127]")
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
    if not SOURCE_KEYS[key] then return nil, "unknown source field" end
  end
  if (s.path == nil) == (s.bufnr == nil) then return nil, "source needs exactly one of path or bufnr" end
  if s.path ~= nil and (type(s.path) ~= "string" or s.path == "" or s.path:find("%z")) then return nil, "invalid source path" end
  if s.bufnr ~= nil and (not positive_integer(s.bufnr) or s.bufnr > 2147483647) then return nil, "invalid source bufnr" end
  if (s.start_line ~= nil and not positive_integer(s.start_line)) or (s.end_line ~= nil and not positive_integer(s.end_line)) then
    return nil, "invalid source line range"
  end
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
  local text, origin = read_source(s)
  if not text then return nil, origin end
  if text:find("%z") then return nil, "source contains a NUL byte" end
  local rows, err = (s.format == "csv" and csv or json)(text)
  if not rows then return nil, err end
  if #rows == 0 then return nil, "source contains no data rows" end
  local out = vim.deepcopy(input)
  out.source = nil
  out.series = {}
  if needs_label then out.labels = {} end
  for i, name in ipairs(s.values) do out.series[i] = { name = name, values = {} }; if uses_x then out.series[i].x = {} end end
  for i, row in ipairs(rows) do
    if needs_label then
      if type(row[s.label]) ~= "string" then return nil, ("row %d label column %s must be a string"):format(i, s.label) end
      out.labels[i] = row[s.label]
    end
    local x
    if uses_x then
      x = number(row[s.x], s.format == "csv")
      if not x then return nil, ("row %d x column %s must be a finite number"):format(i, s.x) end
    end
    for j, name in ipairs(s.values) do
      local value = number(row[name], s.format == "csv")
      if not value then return nil, ("row %d column %s must be a finite number"):format(i, name) end
      out.series[j].values[i] = value
      if x then out.series[j].x[i] = x end
    end
  end
  origin = origin:gsub("[%z\1-\31\127]", function(c) return ("\\x%02X"):format(c:byte()) end)
  return out, ("%s (%d rows)"):format(origin, #rows)
end

return M
