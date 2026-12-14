local M = {}

M.config = {
  max_width = 100,
  height = 8,
  max_bars = 60,
  highlight = true,
  prompt_layer = true,
  split = "vertical",
}

local tool_registered = false
local layer_registered = false
local charts = {}
local next_id = 0
local direct_owner = {}

local function straps_ready(registry)
  return registry.get("fn.system_prompt_layer.project") ~= nil
end

function M.register()
  local ok, registry = pcall(require, "straps.registry")
  if not ok then
    return false, "straps is not on the runtimepath"
  end
  local define = registry.define_default or registry.define
  local entries = require("straps_chartifier.entries")
  if not tool_registered then
    entries.register_tool(define, M.config)
    tool_registered = true
  else
    local current = registry.get("tool.show_chart")
    if current and current.source == entries.TOOL_SRC
      and not vim.deep_equal(current.input_schema, entries.tool_schema(M.config)) then
      entries.define_tool(function(spec) return registry.define(spec, { scope = "global" }) end, M.config)
    end
  end
  if not layer_registered then
    if not straps_ready(registry) then
      return false, "prompt layer not registered: straps setup() has not run"
    end
    entries.register_layer(define)
    layer_registered = true
  end
  return true
end

function M.setup(opts)
  assert(opts == nil or type(opts) == "table", "straps_chartifier: setup options must be a table")
  local config = vim.tbl_deep_extend("force", M.config, opts or {})
  for key, value in pairs(opts or {}) do
    assert(M.config[key] ~= nil, "straps_chartifier: unknown option " .. tostring(key))
    assert(type(value) == type(M.config[key]), "straps_chartifier: invalid type for " .. key)
  end
  for key, minimum in pairs({ max_width = 20, height = 1, max_bars = 1 }) do
    local value = config[key]
    assert(value == value and value < math.huge and value % 1 == 0 and value >= minimum,
      "straps_chartifier: " .. key .. " must be an integer >= " .. minimum)
  end
  assert(config.height <= 40, "straps_chartifier: height must be <= 40")
  assert(config.split == "vertical" or config.split == "horizontal", "straps_chartifier: invalid split")
  M.config = config
  local ok, why = M.register()
  if not ok then
    vim.notify("straps_chartifier: " .. why, vim.log.levels.WARN)
  end
  return M
end

local function count_of(spec)
  if spec.kind == "histogram" then
    return spec.bin_count, "bins"
  end
  if spec.kind == "timeline" then return #spec.spans, "spans" end
  if spec.kind == "boxplot" then return #spec.series, "groups" end
  if not spec.labels then
    local n = 0
    for _, s in ipairs(spec.series) do n = n + #s.values end
    return n, "points"
  end
  return #spec.labels, "labels"
end

local function confirmation(spec, rendered, id, updated)
  local count, noun = count_of(spec)
  local parts = { ((updated and "updated a %s chart" or "opened a %s chart")):format(spec.kind) }
  if spec.title then parts[#parts + 1] = (" — %s"):format(spec.title) end
  parts[#parts + 1] = (" (%d %s, %d series, %d lines); chart_id=%s"):format(count, noun, #spec.series, #rendered.lines, id)
  if spec.provenance then parts[#parts + 1] = "; " .. spec.provenance end
  if #spec.notes > 0 then parts[#parts + 1] = "; " .. table.concat(spec.notes, "; ") end
  if spec.report and #spec.report > 0 then parts[#parts + 1] = "; " .. table.concat(spec.report, "; ") end
  return table.concat(parts)
end

local function owner_for(ctx)
  if ctx == nil or ctx.bufnr == nil then return direct_owner end
  local buf = ctx.bufnr
  if type(buf) == "number" and buf > 0 and buf % 1 == 0 and vim.api.nvim_buf_is_loaded(buf) then return buf end
end

local function candidate_for_update(record, input)
  for key in pairs(input) do
    if key ~= "chart_id" and key ~= "update" and key ~= "series" and key ~= "labels" then
      return nil, "updates accept only chart_id, update, series and labels"
    end
  end
  if input.update ~= "add_series" and input.update ~= "append_points" then
    return nil, 'update must be "add_series" or "append_points"'
  end
  if type(input.series) ~= "table" or not vim.islist(input.series) or #input.series == 0 then
    return nil, "updates need a non-empty series array"
  end
  local candidate = vim.deepcopy(record.input)
  if candidate.kind == "timeline" then
    return nil, "this chart does not support the requested update"
  end
  if input.update == "add_series" then
    if input.labels ~= nil then return nil, "add_series uses the existing labels" end
    vim.list_extend(candidate.series, vim.deepcopy(input.series))
    return candidate
  end
  if #candidate.series ~= #input.series then return nil, "append_points needs one batch per existing series" end
  if (input.labels ~= nil) ~= (candidate.labels ~= nil) then
    return nil, "append_points needs new labels exactly when the original chart has labels"
  end
  if input.labels then
    if type(input.labels) ~= "table" or not vim.islist(input.labels) or #input.labels == 0 then
      return nil, "append_points needs a non-empty labels array"
    end
    vim.list_extend(candidate.labels, vim.deepcopy(input.labels))
  end
  for i, patch in ipairs(input.series) do
    local ser = candidate.series[i]
    if type(patch) ~= "table" or type(patch.values) ~= "table" or not vim.islist(patch.values) or #patch.values == 0 then
      return nil, ("append_points series[%d] needs a non-empty values array"):format(i)
    end
    for key in pairs(patch) do
      if key ~= "values" and key ~= "x" then return nil, "append_points batches accept only values and x" end
    end
    if (ser.x ~= nil) ~= (patch.x ~= nil) or (patch.x ~= nil and
        (type(patch.x) ~= "table" or not vim.islist(patch.x) or #patch.x ~= #patch.values)) then
      return nil, ("append_points series[%d] must match the existing x format"):format(i)
    end
    if input.labels and #input.labels ~= #patch.values then return nil, "append_points needs one label per new value" end
    vim.list_extend(ser.values, vim.deepcopy(patch.values))
    if ser.x then vim.list_extend(ser.x, vim.deepcopy(patch.x)) end
  end
  return candidate
end

local function track(id, record)
  charts[id] = record
  local cleanup
  local function forget(ev)
    local buf = ev.buf
    vim.schedule(function()
      if vim.api.nvim_buf_is_loaded(buf) and (buf ~= record.buf or vim.bo[buf].buflisted) then return end
      charts[id] = nil
      local other = buf == record.buf and record.owner_event or cleanup
      if other then pcall(vim.api.nvim_del_autocmd, other) end
    end)
  end
  cleanup = vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, { buffer = record.buf, callback = forget })
  if record.owner ~= direct_owner then
    record.owner_event = vim.api.nvim_create_autocmd("BufWipeout", { buffer = record.owner, callback = forget })
  end
end

local function scaled(raw, override)
  if not override or next(override) == nil then return raw end
  local copy = vim.deepcopy(raw)
  for axis, scale in pairs(override) do copy[axis .. "scale"] = scale end
  return copy
end

local function normalize_for(record, raw)
  local render = require("straps_chartifier.render")
  local override = record and record.scale_override
  if not override or next(override) == nil then return render.normalize(raw, M.config) end
  local attempts = { override }
  if override.x and override.y then
    attempts[#attempts + 1] = { x = override.x }
    attempts[#attempts + 1] = { y = override.y }
  end
  attempts[#attempts + 1] = {}
  local first_err, last_err
  for _, keep in ipairs(attempts) do
    local spec, err = render.normalize(scaled(raw, keep), M.config)
    if spec then
      for _, axis in ipairs({ "x", "y" }) do
        if keep[axis] then
          spec.report[#spec.report + 1] = ("%s axis %s (set in the chart window)"):format(axis, keep[axis])
        elseif override[axis] then
          spec.report[#spec.report + 1] = ("%s axis back to %s: %s"):format(axis, raw[axis .. "scale"] or "linear", first_err)
        end
      end
      return spec, nil, keep
    end
    first_err, last_err = first_err or err, err
  end
  return nil, last_err
end

local function render_spec(spec)
  local ok, rendered, render_err = pcall(require("straps.registry").call, "fn.chartifier_render", spec)
  if not ok then return nil, rendered end
  if type(rendered) ~= "table" then return nil, render_err or "renderer did not return a chart" end
  return rendered
end

local function toggle_scale(record, axis)
  local function warn(msg) vim.notify("straps_chartifier: " .. tostring(msg), vim.log.levels.WARN) end
  if not record.buf or not vim.api.nvim_buf_is_loaded(record.buf) then return warn("this chart cannot be redrawn") end
  local override = vim.deepcopy(record.scale_override or {})
  local base = record.input[axis .. "scale"] or "linear"
  local target = (override[axis] or base) == "log10" and "linear" or "log10"
  override[axis] = target ~= base and target or nil
  local spec, err = require("straps_chartifier.render").normalize(scaled(record.input, override), M.config)
  if not spec then return warn(("cannot switch %s to %s: %s"):format(axis, target, err)) end
  spec.provenance = record.shown_provenance
  if not spec.width_given then spec.width = math.min(spec.width, record.width) end
  local rendered, render_err = render_spec(spec)
  if not rendered then return warn(render_err) end
  local ok, update_err = pcall(require("straps_chartifier.view").update, record.buf, rendered,
    { title = spec.title, highlight = M.config.highlight })
  if not ok then return warn(update_err) end
  record.scale_override = override
end

function M.show_chart(input, ctx)
  local view = require("straps_chartifier.view")
  local function refusal(err) return "show_chart: " .. tostring(err) end
  if type(input) ~= "table" then return refusal("input must be an object") end
  local owner = owner_for(ctx)
  if not owner then return refusal("chart session is unavailable") end
  local id, raw, provenance, err = input.chart_id
  local record
  if id ~= nil then
    record = type(id) == "string" and charts[id]
    if not record or record.owner ~= owner or not vim.api.nvim_buf_is_loaded(record.buf) then
      return refusal("unknown chart_id in this session")
    end
    raw, err = candidate_for_update(record, input)
    if not raw then return refusal(err) end
    provenance = record.provenance and (record.provenance .. " (original input; chart updated)") or nil
  else
    if input.update ~= nil then return refusal("update requires chart_id") end
    raw, provenance = require("straps_chartifier.source").resolve(input)
    if not raw then return refusal(provenance) end
  end
  local spec, kept
  spec, err, kept = normalize_for(record, raw)
  if not spec then return refusal(err) end
  spec.provenance = provenance

  local win, created
  local function fail(msg)
    if created and vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_win_close, win, true) end
    return refusal(msg)
  end
  if record then
    if not spec.width_given then spec.width = math.min(spec.width, record.width) end
  else
    local ok, window, is_new = pcall(view.window, { split = spec.split or M.config.split })
    if not ok then return refusal(window) end
    win, created = window, is_new
    if not spec.width_given then spec.width = math.max(20, math.min(spec.width, view.text_width(win))) end
  end
  local rendered, render_err = render_spec(spec)
  if not rendered then return fail(render_err) end
  if spec.kind == "histogram" then
    local values = spec.series[1].values
    spec.bin_count = spec.bins
    if vim.iter(values):all(function(v) return v == values[1] end) then spec.bin_count = 1 end
  end
  if spec.kind == "histogram" or spec.kind == "scatter" then raw.labels = nil end
  local opts = { title = spec.title, highlight = M.config.highlight }
  local filled, buf
  local fresh = {}
  if record then
    filled, buf = pcall(view.update, record.buf, rendered, opts)
  else
    opts.cwd = vim.fn.getcwd()
    opts.toggle_scale = function(axis) toggle_scale(fresh, axis) end
    filled, buf = pcall(view.fill, win, rendered, opts)
  end
  if not filled then return fail(buf) end
  if record then
    record.input = raw
    record.shown_provenance = provenance
    if kept then record.scale_override = kept end
  else
    next_id = next_id + 1
    id = tostring(next_id)
    fresh.buf, fresh.owner, fresh.width, fresh.input = buf, owner, spec.width, vim.deepcopy(raw)
    fresh.provenance, fresh.shown_provenance = provenance, provenance
    track(id, fresh)
  end
  return confirmation(spec, rendered, id, record ~= nil)
end

function M.status()
  local layer_state
  if M.config.prompt_layer == false then
    layer_state = "disabled by config.prompt_layer"
  elseif layer_registered then
    layer_state = "registered"
  else
    layer_state = "not registered: straps setup() has not run"
  end
  return { tool = tool_registered, prompt_layer = layer_state, config = M.config }
end

M._reset = function()
  tool_registered = false
  layer_registered = false
end

return M
