dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local source = require("straps_chartifier.source")

local real_require = require
local function with_tabular_error(message, fn)
  package.loaded["straps.tabular"] = nil
  _G.require = function(name)
    if name == "straps.tabular" then error(message, 0) end
    return real_require(name)
  end
  local ok, a, b = pcall(fn)
  _G.require = real_require
  assert(ok, a)
  return a, b
end

local input = { kind = "bar", source = { format = "csv", path = "x.csv", label = "n", values = { "v" } } }

describe("straps without straps.tabular", function()
  it("still resolves charts without a source", function()
    local out = with_tabular_error("module 'straps.tabular' not found:\n\tno field", function()
      return source.resolve({ kind = "bar", labels = { "a" }, series = { { values = { 1 } } } })
    end)
    assert.are.same({ "a" }, out.labels)
  end)

  it("names the missing module for a source chart", function()
    local out, err = with_tabular_error("module 'straps.tabular' not found:\n\tno field", function()
      return source.resolve(input)
    end)
    assert.is_nil(out)
    assert.are.equal("source requires a straps revision with straps.tabular", err)
  end)

  it("reports a load error in straps.tabular as a load error", function()
    local out, err = with_tabular_error("tabular.lua:3: boom\nstack", function() return source.resolve(input) end)
    assert.is_nil(out)
    assert.are.equal("cannot load straps.tabular: tabular.lua:3: boom", err)
  end)

  it("reports the same load error on every call", function()
    local saved = package.loaded["straps.tabular"]
    package.loaded["straps.tabular"] = nil
    package.preload["straps.tabular"] = function() error("tabular.lua:1: boom", 0) end
    local first = select(2, source.resolve(input))
    local second = select(2, source.resolve(input))
    package.preload["straps.tabular"] = nil
    package.loaded["straps.tabular"] = saved
    assert.are.equal("cannot load straps.tabular: tabular.lua:1: boom", first)
    assert.are.equal(first, second)
  end)

  it("checks the source format before loading the module", function()
    local out, err = with_tabular_error("module 'straps.tabular' not found:", function()
      return source.resolve({ kind = "bar", source = { format = "tsv", path = "x" } })
    end)
    assert.is_nil(out)
    assert.are.equal("source format must be csv or json", err)
  end)

  it("checks source with labels before loading the module", function()
    local out, err = with_tabular_error("module 'straps.tabular' not found:", function()
      return source.resolve(vim.tbl_extend("force", input, { labels = { "a" } }))
    end)
    assert.is_nil(out)
    assert.are.equal("source cannot be combined with labels or series", err)
  end)
end)
