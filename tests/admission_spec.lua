local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local registry = require("straps.registry")
local chartifier = require("straps_chartifier")
chartifier.register()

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
