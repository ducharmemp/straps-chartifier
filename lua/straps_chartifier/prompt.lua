local M = {}

M.LAYER = [[# Charts

When a result is numeric and comparative, call show_chart. State the one or two
numbers that support the conclusion and point to the chart for the rest.
For exact values with mixed units or text columns, call show_table when it is
registered and the table has three or more rows; otherwise write a Markdown table.

Use bar for ranked categories and stacked for parts of a total per label.
Use diverging for one signed delta per label and column for grouped columns.
Use stacked_column to compare totals and parts across categories.
Use line for ordered values, scatter for numeric x against y, and stairs for
values that hold until the next point. Use sparkline for compact trends,
histogram for sample counts by bin, and boxplot to compare sample distributions.
Use heatmap for a matrix of values and timeline for start and finish spans.

Let show_chart do the arithmetic: trend fits, stats, transform, compare for
before/after, source group_by with aggregate, and stat references. Quote the
numbers its result reports instead of computing or scripting them.

Keep labels short and pass units via unit. Prefer source for existing CSV or
JSON data. If a command produces the data, run it separately with permission
and save the output to a file before charting it. show_chart does not run commands.
Check the source and row count in the result. In Straps contextual mode,
show_chart is currently denied. Respect the gate. See skill.charting for details.]]

M.SKILL = [[Charting guidance for show_chart, the long form of the "# Charts" prompt section.

Choose the kind from the shape of the data:
- bar: one value per category, ranked. sort="desc" for "which is largest"; keep the input order when the
  order itself carries meaning (pipeline stages, directories in path order).
- stacked: parts of a total per category, one bar per label with the series end to end and the total
  printed. sort orders by the total. Segments are told apart by highlight only, so the legend matters;
  with more than four series, or when the parts are what the reader compares, use column instead.
- diverging: one delta per label (after minus before, regression minus baseline). Negatives draw left of
  a zero axis in StrapsChartNegative, positives right in StrapsChartPositive, each side scaled to its own
  extreme. Takes exactly one series, or two with compare; sort="desc" puts the largest gain first.
- column: a few categories compared side by side, or several series per category (before/after per file).
  Column width shrinks with the label count; past about 15 labels switch to bar.
- stacked_column: one column per label, the series stacked bottom to top, scaled to the largest total.
  Use it when both the totals and their composition are the point; the row total is not printed, so add
  `unit` and keep the label count under about 12 so the columns stay two cells wide.
- line: connect values over ordered labels or numeric x. Supply an x array for every series when using
  numeric x. Series share the axes unless drawn as small multiples.
- scatter: plot one numeric variable against another. Omit labels and supply x as long as values in each
  series (for example, file size against parse time).
- stairs: hold each value until the next point, then draw the change. Use ordered labels or nondecreasing
  numeric x in every series.
- sparkline: show a trend in one row per series. Each row prints its own range and uses it as its scale.
- histogram: pass one series of raw samples and let the tool count samples per bin. bins defaults to 10.
- boxplot: compare distributions using one nonempty sample array per group, with no labels. The chart
  shows the median, quartiles, whiskers and outliers. Sample counts may differ across groups.
- heatmap: compare values in a matrix. Pass row labels and one series per column, with one value per row.
- timeline: draw one row per interval on a shared time axis. Pass spans with label, start and finish;
  require 0 <= start <= finish. Omit series and labels.

Use short, distinct labels in the order you want drawn. Name each series when there are two or more.
Pass unit for y values and x_unit for a numeric x axis. Omit width to use the chart window's text width,
subject to max_width. Raise height for crowded cartesian plots. The result reports dimension clamps.

For line, scatter and stairs, use xlim and ylim to set visible limits and xscale or yscale for log10
when that axis has positive coordinates and bounds. Log x requires numeric x. Use zero_y for a linear
axis that includes zero. Use ticks and grid to mark intervals, style for braille, block or ascii, and
references or annotations to mark data coordinates. For categorical x coordinates, use label positions
starting at 1. Use small_multiples for 2 to 12 categorical series in bar, stacked, column,
stacked_column, line, stairs or sparkline. Each pane can use its own unit. The panes share label
order. Set explicit bounds when the panes need a common cartesian scale.

Use source instead of direct labels and series when the data already exists as CSV with a header or a
JSON array of objects. Supply format, path or loaded bufnr, values (the numeric column names), and
label for categorical data, x for numeric-x charts, or group_by with aggregate for raw rows. Omit
values for aggregate="count". Omit label for boxplot and histogram. Timeline
only takes direct spans. For a loaded buffer, start_line and end_line are 1-based and inclusive, and start_line must include the CSV header.
If a command produces the data, run it separately under the normal execution gate and save CSV or
JSON to a file. Pass that file as source.path and check the returned source and row count. show_chart
does not execute commands. Straps contextual authorization currently denies show_chart, including
calls with literal data. Respect the denial.

Keep the returned chart_id to update that chart from the same session. Set update to "add_series"
with complete series and no new labels. Set update to "append_points" with one batch per existing
series in its original order. For an append, match the original x format and supply new labels if
the chart has labels. Updates use the input before transform or compare: a compare chart takes two
batches (before, then after) and refuses add_series, and a boxplot group_by chart takes one batch of
raw samples per group. Omit kind and source on updates. Timeline has no updates. Move the cursor
onto a plotted datum to see its values below its row, with originals after a transform. Press gf or Enter
for the first valid local file label at the cursor. Use :ls and :buffer to revisit up to 20 charts.

Computed values. show_chart computes these and reports the numbers in its result; quote them rather
than calculating them yourself or writing a script:
- trend = { fit } on line or scatter: linear, exponential, power or logarithmic least-squares fits per
  series, drawn dotted, with coefficients and R² in the result (R² of the log-transformed data for
  exponential and power). Exponential fits also report growth per x unit and doubling or halving time.
  trend = { fit = "moving_average", window } on line draws a trailing average. Fits use every point,
  including points outside xlim and ylim, and are drawn only across each series' own x range.
- stats = true: n, min, max, mean, median, p90, p95, p99, sample sd and sum per series, after any
  transform. Boxplots always report quartiles, whiskers and the outlier count.
- transform: cumulative, delta (drops the first point), index (first value = 100), percent_of_total
  (share of each series' sum) or percent_of_label (share of each label's total across series, a 100%
  stack). cumulative, delta and index refuse sort.
- compare with exactly two series, before then after: difference (after minus before) or percent_change.
  Use it with diverging to show the change per label; the result names the largest and smallest change.
- source.group_by with source.aggregate (sum, mean, median, count, min, max, p90, p95, p99) charts raw
  rows, one per event, as one value per group. count takes no values. For boxplot, group_by without
  aggregate makes one sample group per distinct value.
- references entries take stat (mean, median, min, max, p90, p95, p99) and an optional series index
  instead of value, for example a mean line on a latency plot.

The user can press gl or gL in the chart window to switch the y or x axis between linear and log10. The
next update's result says when the user set an axis that way.

What goes in the reply next to the chart: the conclusion and the one or two numbers it rests on
("parse() takes 68% of the run; the chart ranks the rest"). Do not transcribe the chart into prose.

Pair a chart with set_findings when each bar maps to a file:line, so the user can jump from the ranking to
the code. Pair it with show_diff when the chart compares before and after a change you made.

Use a table when exact values matter more than their ranking, when columns carry different units, or when a
column is text: show_table when it is registered and the table has three or more rows, otherwise a Markdown
table in the reply.]]

return M
