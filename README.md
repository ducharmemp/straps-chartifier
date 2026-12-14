# straps-chartifier

The agent draws numeric results as text charts in a split beside the transcript. An extension for [Straps](https://github.com/ducharmemp/straps).

```
Parse time
lexer │█████████████████ 40 ms
señal │████████▌         20 ms
ast   │                  0 ms
```

When a result is numeric and comparative, such as counts per file, timings before and after, or a value over time, the agent calls the `show_chart` tool instead of writing a long list of numbers. The chart opens in a split window beside the transcript and the reply keeps the one or two numbers that matter. The thirteen chart kinds include bars, columns, lines, scatter plots, histograms, box plots, heatmaps and timelines, and the agent can chart a CSV or JSON file directly. The tool also computes trend-line fits, summary statistics, cumulative and percentage transforms, before/after changes, per-group aggregates and mean or percentile reference lines, and returns the numbers in its result so the agent does not calculate them.

straps-chartifier makes no network requests of its own. Straps sends this extension's tool definition, tool results and prompt text to your session's provider with the rest of the session; the extension sends nothing else and costs nothing on its own. See `:help straps-chartifier-data`.

## Requirements

Neovim 0.11 or newer and Straps. Charting a CSV or JSON file needs a Straps revision from 2026-12-13 or later; straps-suite installs one (`:help straps-chartifier-requirements` names the commit).

## Install

Included in [straps-suite](https://github.com/ducharmemp/straps-suite) as `extensions.chartifier`.

Try it: `nix run github:ducharmemp/straps-chartifier#trynix`. `trynix` is a flake package that starts Neovim with Straps and this extension configured. The repo's `trynix` pins an older Straps that cannot read CSV or JSON files; for those, use the suite's `trynix`. Without a key for TypeSafe, a third-party rating service, the suite's classifier denies every tool call it assesses; with a key it sends agent tool calls to TypeSafe, and some of them to Anthropic or OpenAI under your login. Enter the key with `read -rs TYPESAFE_API_KEY && export TYPESAFE_API_KEY` first. Then run `nix run github:ducharmemp/straps-suite#trynix`.

## Quick start

In a Straps session, ask for numbers that compare, for example "Time each parser stage and chart the result." A chart opens in a split. In the chart, press `g?` for its keys, `gf` to open a `path:line` label under the cursor, and `gl` to switch the y axis between linear and log scale.

## Standalone install

The plugin file registers the extension when Neovim starts, so call `setup()` only to change options or when Straps loads after startup.

lazy.nvim:

```lua
{
  'ducharmemp/straps-chartifier',
  lazy = false,
  dependencies = { 'ducharmemp/straps' },
  main = 'straps_chartifier',
  opts = {},
}
```

Keep your Straps spec with its `setup()` call; lazy.nvim runs it before this extension's setup.

vim.pack (requires Neovim 0.12):

```lua
vim.pack.add({
  'https://github.com/ducharmemp/straps',
  'https://github.com/ducharmemp/straps-chartifier',
})
require('straps').setup()
require('straps_chartifier').setup()
```

Nixvim flake inputs:

```nix
{
  inputs.straps.url = "github:ducharmemp/straps";
  inputs.straps-chartifier.url = "github:ducharmemp/straps-chartifier";
}
```

Nixvim configuration:

```nix
{
  imports = [
    inputs.straps.nixvimModules.default
    inputs.straps-chartifier.nixvimModules.default
  ];
  plugins.straps.enable = true;
  plugins.straps-chartifier.enable = true;
  plugins.straps-chartifier.settings = { split = "horizontal"; };
}
```

## Configuration

Pass options to `setup()` or to the Nixvim `settings` attribute:

| Option | Default | Meaning |
| --- | --- | --- |
| `split` | `"vertical"` | Direction of the chart split. |
| `max_width` | `100` | Maximum chart width in cells. |
| `prompt_layer` | `true` | Add the `# Charts` section to the system prompt. |

See `:help straps-chartifier` for every option.

## File access

A guard is a policy function you install in Straps that can block tool calls. The tool reads a CSV or JSON source file or loaded buffer itself, so a guard you attach to `read_file` does not see or block that read. If you use a guard to limit what the agent reads, see `:help straps-chartifier-source`.

## Documentation

`:help straps-chartifier` covers chart kinds, CSV and JSON sources, axes, chart updates and registry entries. `:checkhealth straps_chartifier` checks registration.

## Development

See [CONTRIBUTING.md](CONTRIBUTING.md) for the test commands.

## License

MIT. See [LICENSE](LICENSE).
