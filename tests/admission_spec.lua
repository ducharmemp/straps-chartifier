local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local registry = require("straps.registry")
local targets = require("straps.contextual_targets")
local chartifier = require("straps_chartifier")
chartifier.register()

local fields = { "outcome", "mode", "targets", "effects", "constraints", "reserved_decisions", "latitude", "unresolved_scope" }
local adapters, assessed = {}, 0
local config = {
  enabled = true, disclosure = { approved = true },
  limits = { max_bytes = 1048576, max_depth = 32, max_items = 10000 },
  receipts = { identity = function() return "fixture" end, validate = function() return true end,
    prepare_adoption = function() return { transcript = "local task" }, {} end,
    adopt = function(_, validate) return validate() end },
  discover = function() return { id = "standing", config_hash = "fixture", sources = {} } end,
  run_human = function(buf, fn) fn({ bufnr = buf, cancelled = function() return false end }) end,
  adopt = function(_, answer) answer(true) end,
  consent_display = function(_, answer) answer(false) end,
  resolve_targets = targets.resolve, validate_targets = targets.validate,
  assessor_factory = function() return {
    synthesize = function(snapshot)
      local spec = { schema_version = 1, task_id = snapshot.task_id, instruction_revision = snapshot.epoch }
      for _, field in ipairs(fields) do spec[field] = { value = {}, sources = { snapshot.adopted[1] } } end
      spec.outcome.value, spec.mode.value = "local task", "implementation"
      return spec, { unsupported_authority = false, untrusted_authority = false, omitted_constraint = false,
        expanded_scope = false, lost_authorization = false, hidden_ambiguity = false }
    end,
    assess = function() assessed = assessed + 1; return { decision = "allow", reasons = {}, effects = {}, source_ids = {} } end,
  } end,
  install = {},
}
for _, name in ipairs({ "human", "loop", "questions", "children" }) do
  local key = name
  config.install[key] = function(adapter) adapters[key] = adapter end
end

local function chart_state()
  local result = {}
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local buf = vim.api.nvim_win_get_buf(win)
    if vim.bo[buf].filetype == "strapschart" then
      result[#result + 1] = { win = win, buf = buf, lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false) }
    end
  end
  return result
end

local function gate(input)
  local ctx = { bufnr = 1 }
  adapters.loop.begin(ctx)
  return registry.gate_tool("show_chart", input, ctx)
end

local cases = { { name = "literal", input = { kind = "bar", labels = { "sample" }, series = { { values = { 17 } } } } } }
local fixtures = {
  { format = "csv", lines = { "label,value", "sample,17" } },
  { format = "json", lines = { '[', '{"label":"sample","value":17}]' } },
}

for _, fixture in ipairs(fixtures) do
  fixture.path_source = { format = fixture.format, label = "label", values = { "value" } }
  fixture.range_source = vim.tbl_extend("force", fixture.path_source, { start_line = 2, end_line = 3 })
  cases[#cases + 1] = { name = fixture.format .. " path", input = { kind = "bar", source = fixture.path_source } }
  cases[#cases + 1] = { name = fixture.format .. " buffer range", input = { kind = "bar", source = fixture.range_source } }
end

local paths, buffers = {}, {}
setup(function()
  for _, fixture in ipairs(fixtures) do
    local path = vim.fn.tempname()
    paths[path] = true
    assert.equals(0, vim.fn.writefile(fixture.lines, path))
    fixture.path_source.path = path
    local buf = vim.api.nvim_create_buf(false, true)
    buffers[buf] = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "outside range", unpack(fixture.lines) })
    vim.api.nvim_buf_set_lines(buf, -1, -1, false, { "outside range" })
    fixture.range_source.bufnr = buf
  end
end)

teardown(function()
  for buf in pairs(buffers) do vim.api.nvim_buf_delete(buf, { force = true }) end
  for path in pairs(paths) do vim.fn.delete(path) end
end)

for _, case in ipairs(cases) do
  it("admits a " .. case.name .. " chart through the ordinary gate", function()
    local existing = {}
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do existing[buf] = true end
    local function new_charts()
      return vim.tbl_filter(function(chart) return not existing[chart.buf] end, chart_state())
    end
    finally(function()
      for _, chart in ipairs(new_charts()) do
        vim.api.nvim_win_close(chart.win, true)
        if vim.api.nvim_buf_is_valid(chart.buf) then vim.api.nvim_buf_delete(chart.buf, { force = true }) end
      end
    end)
    local allowed, reason, run = registry.gate_tool("show_chart", case.input)
    assert.is_true(allowed, tostring(reason))
    local ok, result = run()
    assert.is_true(ok, tostring(result))
    assert.matches("opened a bar chart", result)
    local charts = new_charts()
    assert.equals(1, #charts)
    assert.matches("sample%s+.-17\n", table.concat(charts[1].lines, "\n") .. "\n")
  end)
end

it("denies the same charts at production contextual admission before reading sources", function()
  require("straps.contextual").setup(config)
  adapters.human.create(1)
  adapters.human.submit(1, "local task", function() end)
  local original = chartifier.show_chart
  local calls = 0
  chartifier.show_chart = function(...) calls = calls + 1; return original(...) end
  local before = chart_state()
  local uv = vim.uv or vim.loop
  local open, get_lines = uv.fs_open, vim.api.nvim_buf_get_lines
  local reads = 0
  uv.fs_open = function(name, ...) if paths[name] then reads = reads + 1 end; return open(name, ...) end
  vim.api.nvim_buf_get_lines = function(id, ...) if buffers[id] then reads = reads + 1 end; return get_lines(id, ...) end
  finally(function()
    uv.fs_open, vim.api.nvim_buf_get_lines = open, get_lines
    chartifier.show_chart = original
  end)
  for _, case in ipairs(cases) do
    local allowed, reason, run = gate(case.input)
    assert.is_false(allowed, case.name .. ": " .. tostring(reason))
    assert.matches("contextual authorization denied", reason)
    assert.is_nil(run)
    local receipt = adapters.human.inspect(1)
    assert.is_true(#receipt.assessment.uncertainty.unresolved > 0)
    assert.is_false(receipt.execution_started)
    assert.equals(0, calls)
    assert.equals(0, reads)
    assert.same(before, chart_state())
  end
  assert.equals(0, assessed)
end)
