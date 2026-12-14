dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local source = require("straps_chartifier.source")

describe("source resolution", function()
  local buf, path
  local cap, uv = 1024 * 1024, vim.uv or vim.loop
  before_each(function() buf, path = vim.api.nvim_create_buf(false, true), vim.fn.tempname() end)
  after_each(function()
    if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
    vim.fn.delete(path)
  end)
  local function csv_input(fields, kind)
    return { kind = kind or "bar", source = vim.tbl_extend("force", { format = "csv", label = "n", values = { "v" } }, fields or {}) }
  end
  local function replace_call(object, key, replacement, call)
    local saved = object[key]
    object[key] = replacement
    local ok, result, detail = pcall(call)
    object[key] = saved
    if not ok then error(result) end
    return result, detail
  end
  local function refusal(result, err, expected)
    assert.is_nil(result)
    assert.equals(expected, err)
  end
  local function resolve(lines, spec)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    spec.source.bufnr = buf
    return source.resolve(spec)
  end
  it("maps quoted CSV without mutating input", function()
    local input = { kind = "bar", title = "title", source = { format = "csv", label = "name", values = { "a", "b" } } }
    local result, provenance = resolve({ 'name,a,b', '"a,b",1,2', '"a""b",3,4' }, input)
    assert.same({ "a,b", 'a"b' }, result.labels)
    assert.same({ { name = "a", values = { 1, 3 } }, { name = "b", values = { 2, 4 } } }, result.series)
    assert.equals("title", result.title)
    assert.is_nil(result.source)
    assert.is_nil(input.series)
    assert.matches("2 rows", provenance)
  end)
  it("maps JSON scatter and numeric line x", function()
    for _, kind in ipairs({ "scatter", "line", "stairs" }) do
      local result = resolve({ '[{"x":0,"y":3},{"x":2,"y":4}]' },
        { kind = kind, source = { format = "json", x = "x", values = { "y" } } })
      assert.same({ 0, 2 }, result.series[1].x)
      assert.same({ 3, 4 }, result.series[1].values)
      assert.is_nil(result.labels)
    end
  end)
  it("rejects malformed CSV and data values", function()
    for _, line in ipairs({ '"bad,1', 'bad"x,1', '"bad"x,1', 'ok,nope', 'ok,1,2', 'ok,1e', 'ok,0x10', 'ok,1e999' }) do
      local result, err = resolve({ "name,v", line }, { kind = "bar", source = { format = "csv", label = "name", values = { "v" } } })
      assert.is_nil(result, line)
      assert.is_string(err)
    end
  end)
  it("parses decimal CSV and checks header and line ending syntax", function()
    local result = resolve({ "n,v\r", "a,+1.\r", "b,-.2e+1\r", "c,\t2E-1\t" }, csv_input())
    assert.same({ 1, -2, 0.2 }, result.series[1].values)
    for _, header in ipairs({ "v,v", "n,", ",v" }) do
      local out, err = resolve({ header, "a,1" }, csv_input())
      refusal(out, err, "CSV headers must be non-empty and unique")
    end
    local out, err = resolve({ "n,v\ra,1" }, csv_input())
    refusal(out, err, "invalid CSV line ending")
  end)
  it("rejects invalid JSON row shape and number types", function()
    for _, text in ipairs({ '{}', '[[]]', '[{"name":"a","v":"x"}]', '[{"name":"a","v":null}]', '[{"name":true,"v":1}]' }) do
      local result, err = resolve({ text }, { kind = "bar", source = { format = "json", label = "name", values = { "v" } } })
      assert.is_nil(result)
      assert.is_string(err)
    end
  end)
  it("reads JSON numbers written as strings and numeric labels as the table tools do", function()
    local out = assert(resolve({ '[{"year":2020,"v":"3"},{"year":2021.5,"v":" 4.5 "}]' },
      { kind = "bar", source = { format = "json", label = "year", values = { "v" } } }))
    assert.same({ "2020", "2021.5" }, out.labels)
    assert.same({ 3, 4.5 }, out.series[1].values)
  end)
  it("names a mapped column the source does not have", function()
    for _, case in ipairs({
      { { kind = "bar", source = { format = "json", label = "nam", values = { "v" } } }, 'source has no column "nam"' },
      { { kind = "bar", source = { format = "json", label = "name", values = { "msx" } } }, 'source has no column "msx"' },
      { { kind = "scatter", source = { format = "json", x = "xx", values = { "v" } } }, 'source has no column "xx"' },
    }) do
      local out, err = resolve({ '[{"name":"a","v":1}]' }, case[1])
      refusal(out, err, case[2])
    end
  end)
  it("rejects JSON extensions even in unmapped columns", function()
    for _, token in ipairs({ "01", "+1", "0x1", "1.", "NaN", "Infinity" }) do
      local text = ('[{"n":"a","v":1,"unused":%s}]'):format(token)
      local out, err = resolve({ text }, { kind = "bar", source = { format = "json", label = "n", values = { "v" } } })
      refusal(out, err, "invalid JSON value")
    end
    local input = { kind = "bar", source = { format = "json", label = "n", values = { "v" } } }
    local out, err = resolve({ [=[[{"n":"a","v":1,"\u0076":2}]]=] }, input)
    refusal(out, err, "duplicate JSON object key")
    out, err = resolve({ '[{"n":"a\tb","v":1}]' }, input)
    refusal(out, err, "invalid control character in JSON string")
    out, err = resolve({ '[{"n":"a","v":1}]\0ignored' }, input)
    refusal(out, err, "source contains a NUL byte")
    out = resolve({ [=[[{"n":"a\"b","v":-1.5e+2,"unused":[{},true,false,null]}]]=] }, input)
    assert.same({ 'a"b' }, out.labels)
    assert.same({ -150 }, out.series[1].values)
  end)
  it("checks ranges, size, and conflicting input", function()
    local input = { kind = "bar", labels = {}, source = { format = "csv", label = "n", values = { "v" } } }
    assert.is_nil(resolve({ "n,v", "a,1" }, input))
    input.labels = nil
    input.source.start_line = 0
    assert.is_nil(resolve({ "n,v", "a,1" }, input))
    input.source.start_line = nil
    assert.is_nil(resolve({ "n,v", string.rep("a", 1024 * 1024) }, input))
    input.source.start_line, input.source.end_line = 2, 3
    local result, provenance = resolve({ "ignored", "n,v", "a,1", "ignored" }, input)
    assert.same({ "a" }, result.labels)
    assert.matches(":2%-3", provenance)
  end)
  it("uses loaded file buffer changes over disk", function()
    vim.fn.writefile({ "n,v", "disk,1" }, path)
    vim.api.nvim_buf_set_name(buf, path)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "n,v", "live,2" })
    local result = source.resolve({ kind = "bar", source = { format = "csv", path = path, label = "n", values = { "v" } } })
    assert.same({ "live" }, result.labels)
    vim.api.nvim_buf_delete(buf, { force = true })
    local disk = source.resolve({ kind = "bar", source = { format = "csv", path = path, label = "n", values = { "v" } } })
    assert.is_table(disk)
    assert.same({ "disk" }, disk.labels)
    local out, err = source.resolve(csv_input({ path = path, start_line = 1 }))
    refusal(out, err, "line range requires a loaded buffer")
  end)
  it("opens a home-relative disk path and matches its loaded buffer", function()
    local home = vim.env.HOME
    vim.env.HOME = vim.fn.fnamemodify(path, ":h")
    local ok, err = pcall(function()
      vim.fn.writefile({ "n,v", "disk,1" }, path)
      local input = csv_input({ path = "~/" .. vim.fn.fnamemodify(path, ":t") })
      local out = source.resolve(input)
      assert.is_table(out)
      assert.same({ "disk" }, out.labels)
      vim.api.nvim_buf_set_name(buf, path)
      vim.api.nvim_buf_set_lines(buf, 0, -1, true, { "n,v", "live,2" })
      out = source.resolve(input)
      assert.same({ "live" }, out.labels)
    end)
    vim.env.HOME = home
    if not ok then error(err) end
  end)
  it("does not hide an empty final CSV record in a loaded buffer or range", function()
    local lines = { "n,v", "a,1", "" }
    vim.fn.writefile(lines, path)
    local input = csv_input({ path = path })
    local out, err = source.resolve(input)
    refusal(out, err, "CSV row 2 has 1 field; the header has 2")
    vim.api.nvim_buf_set_name(buf, path)
    vim.api.nvim_buf_set_lines(buf, 0, -1, true, lines)
    out, err = source.resolve(input)
    refusal(out, err, "CSV row 2 has 1 field; the header has 2")
    vim.api.nvim_buf_set_lines(buf, -1, -1, true, { "ignored" })
    input.source.end_line = 3
    out, err = source.resolve(input)
    refusal(out, err, "CSV row 2 has 1 field; the header has 2")
  end)
  it("does not repair an invalid final CR using fixendofline", function()
    vim.bo[buf].endofline, vim.bo[buf].fixendofline = false, true
    local out, err = resolve({ "n,v", "a,1\r" }, csv_input())
    refusal(out, err, "invalid CSV line ending")
  end)
  it("accepts a loaded path range and reads only the selected lines", function()
    vim.api.nvim_buf_set_name(buf, path)
    vim.api.nvim_buf_set_lines(buf, 0, -1, true, { string.rep("x", cap + 1), "n,v", "selected,3" })
    local out, provenance = source.resolve(csv_input({ path = path, start_line = 2 }))
    assert.same({ "selected" }, out.labels)
    assert.equals(path .. ":2-3 (1 rows)", provenance)
    vim.api.nvim_buf_set_lines(buf, 0, -1, true, { "n,v", "selected,3", string.rep("x", cap + 1) })
    out = source.resolve(csv_input({ path = path, end_line = 2 }))
    assert.same({ "selected" }, out.labels)
  end)
  it("rejects oversized buffer ranges before copying lines and accepts the byte limit", function()
    for _, opts in ipairs({ { true, true, false }, { false, true, false }, { false, true, true }, { false, false, false } }) do
      vim.bo[buf].endofline, vim.bo[buf].fixendofline, vim.bo[buf].binary = opts[1], opts[2], opts[3]
      local label_size = cap - 6 - (opts[1] and 1 or 0)
      vim.api.nvim_buf_set_lines(buf, 0, -1, true, { "n,v", string.rep("a", label_size) .. ",1" })
      local input = csv_input({ bufnr = buf })
      local out = source.resolve(input)
      assert.equals(label_size, #out.labels[1])
      vim.api.nvim_buf_set_lines(buf, -2, -1, true, { string.rep("a", label_size + 1) .. ",1" })
      local calls = 0
      local out_err
      out, out_err = replace_call(vim.api, "nvim_buf_get_lines", function() calls = calls + 1; return {} end,
        function() return source.resolve(input) end)
      refusal(out, out_err, "source exceeds 1048576 bytes")
      assert.equals(0, calls)
    end
  end)
  it("reads a valid suffix after a short disk read", function()
    vim.fn.writefile({ "n,v", "first,1", "second,2" }, path)
    local original, offsets = uv.fs_read, {}
    local out = replace_call(uv, "fs_read", function(fd, size, offset)
      offsets[#offsets + 1] = offset
      return original(fd, math.min(size, 12), offset)
    end, function() return source.resolve(csv_input({ path = path })) end)
    assert.same({ "first", "second" }, out.labels)
    assert.same({ 0, 12, 21 }, offsets)
  end)
  it("checks both descriptor size and bytes read against the file cap", function()
    local input = csv_input({ path = path })
    vim.fn.writefile({ "n,v", string.rep("a", cap - 6) .. ",1" }, path, "b")
    local out = source.resolve(input)
    assert.equals(cap - 6, #out.labels[1])
    vim.fn.writefile({ "n,v", string.rep("a", cap - 5) .. ",1" }, path, "b")
    local function read() return source.resolve(input) end
    local _, err = replace_call(uv, "fs_read", function() error("oversized descriptor read") end, read)
    refusal(_, err, "source exceeds 1048576 bytes")
    out, err = replace_call(uv, "fs_fstat", function() return { type = "file", size = 0 } end, read)
    refusal(out, err, "source exceeds 1048576 bytes")
  end)
  it("validates source shape and chart mappings before reading", function()
    local cases = {
      { csv_input(), "source needs exactly one of path or bufnr" },
      { csv_input({ path = path, bufnr = buf }), "source needs exactly one of path or bufnr" },
      { csv_input({ path = "a\0b" }), "invalid source path" },
      { csv_input({ bufnr = 2 ^ 32 + buf }), "invalid source bufnr" },
      { csv_input({ bufnr = buf, start_line = false }), "invalid source line range" },
      { csv_input({ bufnr = buf, end_line = 1.5 }), "invalid source line range" },
      { csv_input({ bufnr = buf, end_line = 2 }), "invalid source line range" },
      { csv_input({ bufnr = buf, typo = "v" }), "source has unknown key typo" },
      { csv_input({ bufnr = buf, values = { "v", "v" } }), "source value columns must be unique" },
      { csv_input({ bufnr = buf, values = { false } }), "invalid source value column" },
      { csv_input({ bufnr = buf, values = { "v", "n" } }, "histogram"), "histogram source requires exactly one value column" },
      { csv_input({ bufnr = buf, values = { "v", "n" } }, "diverging"), "diverging source requires exactly one value column" },
      { csv_input({ bufnr = buf }, "timeline"), "timeline uses spans instead of source" },
      { csv_input({ bufnr = buf }, "unknown"), "invalid source chart kind" },
      { csv_input({ bufnr = buf, label = "" }), "source label column is required" },
      { csv_input({ bufnr = buf, x = "v" }), "source x is only supported for scatter, line, and stairs" },
      { csv_input({ bufnr = buf, x = "v" }, "line"), "source label is only supported for categorical charts" },
      { { kind = "scatter", source = { bufnr = buf, format = "csv", values = { "v" } } }, "source x column is required" },
    }
    for _, case in ipairs(cases) do
      local out, err = replace_call(vim.api, "nvim_buf_get_lines", function() error("invalid source read") end,
        function() return source.resolve(case[1]) end)
      refusal(out, err, case[2])
    end
  end)
  it("maps histogram samples and boxplot groups without a label", function()
    local input = { kind = "histogram", source = { format = "csv", values = { "v" } } }
    local out = resolve({ "v,w", "1,3", "2,4" }, input)
    assert.is_nil(out.labels)
    assert.same({ { name = "v", values = { 1, 2 } } }, out.series)
    input.kind, input.source.values = "boxplot", { "v", "w" }
    out = resolve({ "v,w", "1,3", "2,4" }, input)
    assert.is_nil(out.labels)
    assert.same({ { name = "v", values = { 1, 2 } }, { name = "w", values = { 3, 4 } } }, out.series)
  end)
  it("rejects nonregular paths and excessive rows or mappings", function()
    local result = source.resolve({ kind = "bar", source = { format = "csv", path = "/dev/null", label = "n", values = { "v" } } })
    assert.is_nil(result)
    local lines = { "n,v" }
    for _ = 1, 10001 do lines[#lines + 1] = "a,1" end
    assert.is_nil(resolve(lines, { kind = "bar", source = { format = "csv", label = "n", values = { "v" } } }))
    local values = {}; for i = 1, 101 do values[i] = "v" end
    assert.is_nil(resolve({ "n,v", "a,1" }, { kind = "bar", source = { format = "csv", label = "n", values = values } }))
  end)
end)

describe("source group_by", function()
  local buf
  before_each(function() buf = vim.api.nvim_create_buf(false, true) end)
  after_each(function() vim.api.nvim_buf_delete(buf, { force = true }) end)
  local ROWS = { "endpoint,ms,bytes", "/a,10,1", "/b,40,2", "/a,30,3", "/b,20,4", "/a,20,5", "/c,5,6" }
  local function resolve(input, lines)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines or ROWS)
    input.source.format, input.source.bufnr = "csv", buf
    return source.resolve(input)
  end

  it("aggregates value columns per group in first-appearance order", function()
    local out, provenance = resolve({ kind = "bar", source = { group_by = "endpoint", aggregate = "mean", values = { "ms", "bytes" } } })
    assert.same({ "/a", "/b", "/c" }, out.labels)
    assert.same({ 20, 30, 5 }, out.series[1].values)
    assert.same({ 3, 3, 6 }, out.series[2].values)
    assert.matches("%(6 rows, 3 groups, aggregate=mean%)$", provenance)
    for aggregate, expected in pairs({ sum = { 60, 60, 5 }, median = { 20, 30, 5 }, min = { 10, 20, 5 }, max = { 30, 40, 5 } }) do
      out = resolve({ kind = "bar", source = { group_by = "endpoint", aggregate = aggregate, values = { "ms" } } })
      assert.same(expected, out.series[1].values, aggregate)
    end
    out = resolve({ kind = "bar", source = { group_by = "endpoint", aggregate = "p90", values = { "ms" } } })
    assert.is_true(math.abs(out.series[1].values[1] - 28) < 1e-9)
    assert.same({ 38, 5 }, { out.series[1].values[2], out.series[1].values[3] })
  end)

  it("counts rows per group without values", function()
    local out = resolve({ kind = "column", source = { group_by = "endpoint", aggregate = "count" } })
    assert.same({ { name = "count", values = { 3, 2, 1 } } }, out.series)
  end)

  it("splits boxplot samples by group", function()
    local out = resolve({ kind = "boxplot", source = { group_by = "endpoint", values = { "ms" } } })
    assert.same({ { name = "/a", values = { 10, 30, 20 } }, { name = "/b", values = { 40, 20 } }, { name = "/c", values = { 5 } } },
      out.series)
    assert.is_nil(out.labels)
  end)

  it("lets diverging take two columns for compare", function()
    local out = resolve({ kind = "diverging", compare = "difference",
      source = { group_by = "endpoint", aggregate = "sum", values = { "ms", "bytes" } } })
    assert.equals(2, #out.series)
    local _, err = resolve({ kind = "diverging", source = { group_by = "endpoint", aggregate = "sum", values = { "ms", "bytes" } } })
    assert.equals("diverging source requires exactly one value column", err)
  end)

  it("refuses an aggregate that overflows and reads numeric group keys from JSON", function()
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { [[ [{"g":1,"v":1e308},{"g":1,"v":1e308},{"g":2,"v":3}] ]] })
    local out, err = source.resolve({ kind = "bar", source = { format = "json", bufnr = buf, group_by = "g", aggregate = "sum",
      values = { "v" } } })
    assert.is_nil(out)
    assert.equals("aggregate sum of column v overflows in group 1", err)
    out = source.resolve({ kind = "bar", source = { format = "json", bufnr = buf, group_by = "g", aggregate = "mean",
      values = { "v" } } })
    assert.same({ "1", "2" }, out.labels)
    assert.same({ 1e308, 3 }, out.series[1].values)
  end)

  it("refuses invalid grouping", function()
    local function refusal(src, kind, expected)
      local out, err = resolve({ kind = kind or "bar", source = src })
      assert.is_nil(out)
      assert.equals(expected, err)
    end
    refusal({ group_by = "endpoint", values = { "ms" } }, "bar", "source aggregate is required with group_by for bar")
    refusal({ aggregate = "sum", label = "endpoint", values = { "ms" } }, "bar", "source aggregate requires group_by")
    refusal({ group_by = "endpoint", aggregate = "mode", values = { "ms" } }, "bar",
      "source aggregate must be sum, mean, median, count, min, max, p90, p95 or p99")
    refusal({ group_by = "endpoint", aggregate = "count", values = { "ms" } }, "bar", "source aggregate=count takes no values")
    refusal({ group_by = "endpoint", aggregate = "sum", label = "endpoint", values = { "ms" } }, "bar",
      "source group_by replaces label; pass one of them")
    refusal({ group_by = "endpoint", values = { "ms" } }, "histogram",
      "source group_by is only supported for categorical charts and boxplot")
    refusal({ group_by = "endpoint", aggregate = "mean", x = "bytes", values = { "ms" } }, "scatter",
      "source group_by is only supported for categorical charts and boxplot")
    refusal({ group_by = "endpoint", aggregate = "mean", values = { "ms" } }, "boxplot",
      "boxplot group_by takes no aggregate; each group becomes a series of samples")
    refusal({ group_by = "region", aggregate = "sum", values = { "ms" } }, "bar", 'source has no column "region"')
  end)
end)
