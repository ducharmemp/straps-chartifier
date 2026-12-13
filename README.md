# straps-chartifier

A `show_chart` tool for [straps.nvim](https://github.com/ducharmemp/straps) agents, plus a `# Charts` system-prompt section and a `skill.charting` entry that send the agent to the tool whenever a result is numeric and comparative: counts per file, timings before and after, sizes, a distribution, a value over time. The chart opens in a scratch split beside the transcript, one highlight group per series, and the agent's reply keeps the one or two numbers the decision turns on.

```
Parse time
lexer │█████████████████ 40 ms
señal │████████▌         20 ms
ast   │                  0 ms
```

## Kinds

| Kind | Draws | Takes |
| --- | --- | --- |
| `bar` | One horizontal bar per label, eighth-cell precision; several series stack as sub-rows under each label. | values >= 0 |
| `stacked` | One horizontal bar per label with the series laid end to end, each segment in its own highlight group, the row total printed; `sort` orders by the total. | values >= 0 |
| `diverging` | One series of deltas: negatives draw left of a zero axis in `StrapsChartNegative`, positives right in `StrapsChartPositive`, each side scaled to its own extreme, values signed. | one series, any number |
| `column` | Vertical columns, one gutter with the maximum and `0`, labels under the axis or numbered with a legend when they do not fit. | values >= 0 |
| `stacked_column` | One column per label, the series stacked bottom to top and scaled to the largest total; `sort` orders by the total. | values >= 0 |
| `line` | Connected points over category positions or numeric x coordinates. | finite values, optional `x` per series |
| `scatter` | Points for two numeric variables on shared axes. | finite values and `x` of the same length per series; omit labels |
| `sparkline` | One row per series: `name ▁▃█▁ min..max`, scaled to the series' own range. | any number |
| `histogram` | One series of raw samples, binned by the tool (`bins`, default 10), drawn as a bar chart of counts. | any number |
| `stairs` | Holds each value until the next x coordinate, then draws the change. | finite values; optional nondecreasing `x` per series |
| `boxplot` | One distribution per series on a shared scale, with quartiles, median, whiskers and outliers. | one nonempty sample array per group; omit labels |
| `heatmap` | A numeric matrix with one row per label and one column per series. Cell background colors run from the matrix minimum to its maximum. | one finite value per row in each series |
| `timeline` | One horizontal time span per row on a shared scale. | `spans` records `{ label, start, finish }` with `0 <= start <= finish`; omit `series` and `labels` |

Pass direct data as `series = [{ name?, values, x? }]` with one `labels` entry per value for categorical charts. For numeric-x `line` and `stairs`, supply `x` for every series and omit `labels` unless you want point labels. `title`, `unit`, `width`, `height` and `split` are optional. Use `sort = "asc"` or `"desc"` on supported categorical charts to order by the first series, or by the row total for the stacked kinds. `width` clamps to 20 through `max_width` and `height` to 1 through 40. The result reports any clamp. Invalid input returns `show_chart: <reason>` without replacing the chart.

## Plot a CSV or JSON source

If the data comes from a command, run it separately with the normal Straps execution permissions and save its CSV or JSON output to a file. Then call `show_chart` with the chart kind and a `source`, for example:

```json
{
  "kind": "line",
  "title": "Parse time per iteration",
  "unit": "ms",
  "source": { "format": "csv", "path": "timings.csv", "x": "iteration", "values": ["parse_ms"] }
}
```

The CSV needs a header with unique column names. JSON must be an array of row objects. A numeric column takes JSON numbers or strings holding a decimal number, as `show_table` and `show_tree` read them, and a label column takes text or numbers. A mapped column the source lacks is refused with `source has no column "<name>"`. `source.values` maps each named numeric column to a series. Use `source.label` for a categorical label column and `source.x` for scatter or numeric-x line and stairs. Omit the label for a histogram or boxplot. A histogram takes one numeric column. Use direct `series` for boxplot groups with different sample counts. A timeline takes direct `spans` only.

Provide either the `path` to a regular file or a loaded `bufnr`. A loaded buffer matching the path takes precedence over disk, including unsaved edits. On a loaded buffer, `start_line` and `end_line` set 1-based inclusive bounds. Omit either bound to use the start or end of the buffer. Include the CSV header or the complete JSON array in the range. Do not combine `source` with direct `labels` or `series`. The source limits are 1 MiB, 10,000 data rows and 100 value columns. The chart kind's limits also apply. A UTF-8 byte-order mark at the start of the source is dropped, and control characters in a refusal reason are escaped. Straps' `straps.tabular` module reads and parses the source, so `source` needs a Straps revision that has it; on an older Straps, a `source` call is refused with `source requires a straps revision with straps.tabular`, and charts without `source` still work.

Check the chart and tool result for the source and row count. Direct command execution from `show_chart` is deferred; the tool reads the supplied file or buffer without running a command.

## Axes and separate panes

For `line`, `scatter` and `stairs`, use `xlim` and `ylim` to set visible bounds as increasing `[low, high]` pairs. `xscale` and `yscale` default to `linear`; `log10` requires positive coordinates and bounds on that axis, and requires numeric x on the x axis. Use `zero_y = true` to include zero on a linear y axis. An explicit `ylim` must then include zero. For a labeled x axis without numeric `x`, use 1-based category positions in coordinate options.

Set `ticks` to request 2–10 ticks and `grid = true` to draw grid lines. `style` accepts `braille` (default), `block` or `ascii`. Pass `x_unit` for the x axis and `unit` for the y axis. Use `references` with `{ axis, value, label? }` records for reference lines and `annotations` with `{ x, y, text }` records for labels at data coordinates.

Use `small_multiples = true` for 2–12 categorical series in `bar`, `stacked`, `column`, `stacked_column`, `line`, `stairs` or `sparkline`. The chart draws one pane per series, with the same label order and a scale calculated for each pane unless you set explicit bounds. A series can set its own `unit`. Stacked kinds draw a single unstacked series in each pane.

## Inspect, revisit and update charts

Press `g?` in a chart to see its key reference. The chart winbar shows `g? keys`.
A new chart reuses the chart split in the current tab or opens one if none is visible. Chartifier keeps up to 20 chart buffers in memory. Find them with `:ls` and reopen one with `:buffer {number}`. Move the cursor onto a plotted datum to see its original value below the chart row. When marks overlap, the inspector lists their values in order. Press `gf` or `Enter` to open the first valid local `path` or `path:line` label at the cursor. Relative paths resolve from the working directory where the chart was created.

The result includes `chart_id`. Use it from the same session, with `update` and `series`, to redraw that chart in place, even if it is hidden. `add_series` adds complete series using the existing labels. `append_points` takes one `{ values, x? }` batch per existing series, in the original order. Supply matching x arrays for numeric-x series and new `labels` if the original chart had labels. Omit `kind`, `source` and other chart options on updates. Updates use the stored data rather than rereading the source. Timeline does not support updates, and the normal chart validation still applies. An evicted or deleted chart cannot be updated.

## Install

With nixvim, import the module next to straps':

```nix
imports = [ straps.nixvimModules.default straps-chartifier.nixvimModules.default ];
plugins.straps.enable = true;
plugins.straps-chartifier.enable = true;
plugins.straps-chartifier.settings.split = "horizontal";
```

With any other plugin manager, put this repository on the runtimepath after straps and call, after `require("straps").setup()`:

```lua
require("straps_chartifier").setup({})
```

The order matters for the prompt section. straps composes the system prompt from `fn.system_prompt_layer.*` entries in registration order, so `register()` defines `fn.system_prompt_layer.chartifier` only once straps' own layers exist. The plugin file registers at load and again on `VimEnter`, which covers a straps whose `setup()` ran at startup; a straps loaded later needs the explicit `setup()` call. `setup()` warns with `straps_chartifier: <reason>` when registration is incomplete. `require("straps_chartifier").status().prompt_layer` reports `registered`, `disabled by config.prompt_layer`, or `not registered: straps setup() has not run`.

The ordinary Straps gate treats `show_chart` as `read`. Straps contextual authorization currently denies the tool before it draws a chart or reads source data, including calls that contain only literal values.

## Configuration

`:help straps-chartifier` documents setup, tools and status. `:checkhealth straps_chartifier` reports registration without drawing. Setup rejects unknown keys and invalid types; numeric sizes must be integers (`max_width >= 20`, `height` 1–40, `max_bars >= 1`).

Every key of `require("straps_chartifier").config` (`lua/straps_chartifier/init.lua`) can be passed to `setup()`:

| Key | Default | Meaning |
| --- | --- | --- |
| `max_width` | `100` | Chart width cap in cells; `width` in a call clamps to it. A call without `width` draws at the chart window's text width, capped at `max_width`. |
| `height` | `8` | Plot height in rows for `column`, `stacked_column`, `line`, `scatter` and `stairs` when the call passes none. |
| `max_bars` | `60` | Cap on categorical labels, histogram bins, boxplot groups, heatmap rows and columns, and timeline spans. |
| `highlight` | `true` | Place extmarks from the renderer's spans. |
| `prompt_layer` | `true` | Emit the `# Charts` section; `false` makes the layer return nil. |
| `split` | `"vertical"` | Default split direction; a call's `split` overrides it. |

Highlight groups `StrapsChartSeries1`..`StrapsChartSeries8`, `StrapsChartAxis` (links to `Comment`), `StrapsChartTitle` (links to `Title`), `StrapsChartPositive` (`DiffAdd`) and `StrapsChartNegative` (`DiffDelete`) are defined with `default = true`; a colorscheme or `nvim_set_hl` call wins. `StrapsChartHeat1`..`StrapsChartHeat8` set the heatmap colors from low to high.

## Registry entries

| Entry | Signature | Default |
| --- | --- | --- |
| `tool.show_chart` | `(input, ctx) -> string` | Normalize the input, draw through `fn.chartifier_render`, open the split; capability `read`. |
| `fn.chartifier_render` | `(spec) -> { lines, spans, regions? }` | `lua/straps_chartifier/render.lua`. Highlight `spans` are `{ row, col_start, col_end, group }`; inspection `regions` are `{ row, col_start, col_end, text, label? }`. Positions use 0-based rows and byte columns with an exclusive end. `:StrapsEdit fn.chartifier_render` replaces the renderer. |
| `fn.system_prompt_layer.chartifier` | `(opts) -> string\|nil` | `lua/straps_chartifier/prompt.lua` `LAYER`. |
| `skill.charting` | prose | `lua/straps_chartifier/prompt.lua` `SKILL`: picking a kind, labels, units, what to say beside a chart. |

## Tests

```sh
nix develop
busted tests/render_spec.lua
for t in tests/*_spec.lua; do busted "$t" || exit 1; done
```

`STRAPS_ROOT` names the straps checkout the specs load; the devShell sets it to the flake input, and `tests/helpers.lua` falls back to `.ref/straps` then `../straps`. One busted process per spec file: the specs assume a fresh Neovim.
