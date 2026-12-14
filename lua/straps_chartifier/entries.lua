local M = {}

local TOOL_DOC = "Plot comparative data in a scratch split. For a new chart, give kind and direct series, a CSV/JSON source,"
  .. " or spans for a timeline. Prefer source over transcribing numeric data. Source files and loaded buffer ranges are read"
  .. " without executing commands; the chart reports the source and row count. Returns chart_id for same-session updates."
  .. " The result reports the numbers it computes (trend fits, stats, compare extremes, stat references); quote them"
  .. " instead of computing them yourself."
  .. " Move the cursor over a plotted datum to inspect its value; gf or Enter follows local file labels."
  .. " Invalid inputs return 'show_chart: <reason>' without replacing the chart. See skill.charting for chart selection."

local axis = { type = "string", enum = { "x", "y" } }
local scale = { type = "string", enum = { "linear", "log10" } }
local function limits(axis_name)
  return { type = "array", items = { type = "number" }, minItems = 2, maxItems = 2,
    description = axis_name .. " limits [low,high] for line, scatter or stairs." }
end

local function tool_schema(config)
  return {
    type = "object",
    properties = {
      kind = {
        type = "string",
        enum = require("straps_chartifier.render").KINDS,
        description = "Chart kind.",
      },
      title = { type = "string", description = "Title shown in the winbar and as the first line." },
      labels = { type = "array", items = { type = "string" },
        description = "One label per categorical data point; heatmap labels its rows. Omit for scatter, histogram, boxplot and timeline." },
      series = {
        type = "array",
        items = {
          type = "object",
          properties = {
            name = { type = "string", description = "Series name, printed in the legend." },
            values = { type = "array", items = { type = "number" }, description = "One value per label." },
            x = { type = "array", items = { type = "number" },
              description = "One x per value. Required for scatter, optional for line and stairs." },
            unit = { type = "string", description = "Unit for this pane when small_multiples is true." },
          },
          required = { "values" },
        },
        description = "Direct data, exclusive with source. Boxplot groups and histogram samples do not need labels.",
      },
      unit = { type = "string", description = "Unit suffix for printed values, e.g. 'ms', 'KB', '%'." },
      x_unit = { type = "string", description = "Unit for the numeric x axis of line, scatter and stairs." },
      sort = { type = "string", enum = { "none", "asc", "desc" },
        description = "Sort categorical labels by the first series, or the total for stacked kinds. Omit for stairs and special kinds." },
      bins = { type = "integer", description = "Histogram bin count (default 10)." },
      width = { type = "integer", description = ("Chart width in cells, 20 to %d (default: the chart window's"
        .. " text width, at most %d)."):format(config.max_width, config.max_width) },
      height = { type = "integer", description = ("Plot height in rows, 1 to 40, for column, stacked_column,"
        .. " line, scatter and stairs (default %d)."):format(config.height) },
      source = { type = "object", additionalProperties = false, required = { "format" }, properties = {
        format = { type = "string", enum = { "csv", "json" }, description = "CSV with a header or a JSON array of row objects." },
        path = { type = "string", description = "Regular file path; a loaded file buffer takes precedence." },
        bufnr = { type = "integer", description = "Loaded buffer number, exclusive with path." },
        start_line = { type = "integer", description = "First buffer line, header included; inclusive, 1-based." },
        end_line = { type = "integer", description = "Last line of a buffer range, inclusive, 1-based." },
        label = { type = "string", description = "Categorical label column; omit when group_by is set." },
        values = { type = "array", items = { type = "string" },
          description = "Numeric columns, one per series. Required unless aggregate is count." },
        group_by = { type = "string", description = "Column whose distinct values become the labels (boxplot: the"
          .. " groups), in first-appearance order. Categorical kinds and boxplot only." },
        aggregate = { type = "string", enum = { "sum", "mean", "median", "count", "min", "max", "p90", "p95", "p99" },
          description = "How group_by combines each value column; required with group_by. Boxplot takes none: each group"
            .. " becomes a sample series." },
        x = { type = "string", description = "Numeric x column for scatter or numeric-x line/stairs." },
      }, description = "CSV/JSON source in place of direct series and labels; max 1 MiB, 10,000 rows and 100 value"
        .. " columns. group_by with aggregate charts per-group totals, means or percentiles of raw rows." },
      xlim = limits("X"), ylim = limits("Y"), xscale = scale, yscale = scale,
      zero_y = { type = "boolean", description = "Include zero on the line/scatter/stairs y axis." },
      ticks = { type = "integer", minimum = 2, maximum = 10, description = "Requested tick count on cartesian axes." },
      grid = { type = "boolean", description = "Draw a cartesian tick grid." },
      style = { type = "string", enum = { "braille", "block", "ascii" }, description = "Line, scatter and stairs drawing style." },
      references = { type = "array", items = { type = "object", required = { "axis" }, properties = {
        axis = axis, value = { type = "number" }, label = { type = "string" },
        stat = { type = "string", enum = { "mean", "median", "min", "max", "p90", "p95", "p99" },
          description = "Compute the line position from a series instead of value." },
        series = { type = "integer", minimum = 1, description = "1-based series for stat (default 1)." },
      } }, description = "Cartesian reference lines; each takes exactly one of value or stat." },
      trend = { type = "object", additionalProperties = false, required = { "fit" }, properties = {
        fit = { type = "string", enum = { "linear", "exponential", "power", "logarithmic", "moving_average" } },
        window = { type = "integer", minimum = 2,
          description = "Points per moving average; required for moving_average, 2 to one less than the series length." },
      }, description = "Fit per series on line or scatter (moving_average: line only); the result reports coefficients and R²." },
      stats = { type = "boolean", description = "Report n, min, max, mean, median, p90, p95, p99, sd and sum per series." },
      transform = { type = "string", enum = { "cumulative", "delta", "index", "percent_of_total", "percent_of_label" },
        description = "Derive each series before drawing. delta drops the first point; index sets the first value to 100." },
      compare = { type = "string", enum = { "difference", "percent_change" },
        description = "Combine two series (before, after) into one: after minus before, or percent change from before." },
      annotations = { type = "array", items = { type = "object", required = { "x", "y", "text" }, properties = {
        x = { type = "number" }, y = { type = "number" }, text = { type = "string" },
      } }, description = "Cartesian labels at data coordinates." },
      spans = { type = "array", items = { type = "object", required = { "label", "start", "finish" }, properties = {
        label = { type = "string" }, start = { type = "number" }, finish = { type = "number" },
      } }, description = "Timeline spans with 0 <= start <= finish; one row per span." },
      small_multiples = { type = "boolean", description = "Draw each categorical series in its own pane with the same label order." },
      chart_id = { type = "string", description = "ID returned when the chart opened; omit kind when updating." },
      update = { type = "string", enum = { "add_series", "append_points" },
        description = "Update a same-session chart. Provide new series or point batches; append new labels for a labeled chart." },
      split = { type = "string", enum = { "vertical", "horizontal" }, description = "Split direction." },
    },
  }
end

local TOOL_SRC = [[return function(input, ctx)
  return require("straps_chartifier").show_chart(input, ctx)
end]]

local RENDER_SRC = [[return function(spec)
  return require("straps_chartifier.render").render(spec)
end]]

local LAYER_SRC = [[return function(opts)
  local chartifier = require("straps_chartifier")
  if chartifier.config.prompt_layer == false then
    return nil
  end
  return require("straps_chartifier.prompt").LAYER
end]]

M.TOOL_SRC = TOOL_SRC
M.tool_schema = tool_schema

function M.define_tool(define, config)
  define({
    name = "tool.show_chart",
    kind = "tool",
    doc = TOOL_DOC,
    input_schema = tool_schema(config),
    capability = "read",
    source = TOOL_SRC,
  })
end

function M.register_tool(define, config)
  M.define_tool(define, config)
  define({
    name = "fn.chartifier_render",
    kind = "fn",
    doc = "Draw a normalized chart spec."
      .. " (spec) -> { lines = string[], spans = { row, col_start, col_end, group }[], regions? = { row, col_start, col_end, text, label? }[] }."
      .. " Rows and byte columns are 0-based, col_end exclusive. Regions describe original data for cursor inspection.",
    source = RENDER_SRC,
  })
  define({
    name = "skill.charting",
    kind = "skill",
    doc = "Before calling show_chart: picking the kind, labels, units, and what the reply says beside a chart.",
    source = require("straps_chartifier.prompt").SKILL,
  })
end

function M.register_layer(define)
  define({
    name = "fn.system_prompt_layer.chartifier",
    kind = "fn",
    doc = "Prompt layer: \"# Charts\" section nudging the agent toward show_chart for numeric results.",
    source = LAYER_SRC,
  })
end

return M
