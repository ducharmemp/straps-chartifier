# Contributing to straps-chartifier

## Run the tests

The development shell provides Neovim, busted and nlua, and sets `STRAPS_ROOT` to the flake's Straps input unless `STRAPS_ROOT` is already set.

1. Run one spec:

   ```sh
   nix develop --no-write-lock-file -c busted tests/render_spec.lua
   ```

2. Run every spec, one busted process per file, because the specs assume a fresh Neovim:

   ```sh
   nix develop --no-write-lock-file -c bash -c 'fail=0; for s in tests/*_spec.lua; do busted "$s" || fail=1; done; exit "$fail"'
   ```

   Each spec prints `N successes / 0 failures` when it passes, and the command exits 0 when every spec passes.

`STRAPS_ROOT` names the Straps checkout the specs load. Without it, `tests/helpers.lua` falls back to `.ref/straps`, then `../straps`.

Known issue: the flake's locked Straps input has neither `straps.tabular` nor `straps.contextual_targets`. With the development shell's default `STRAPS_ROOT`, `tests/source_spec.lua` fails with `source requires a straps revision with straps.tabular` and with errors such as `attempt to index local 'out' (a nil value)`, where a spec indexes the nil that `source.resolve` returns. `tests/tool_spec.lua` fails with `show_chart: source requires a straps revision with straps.tabular`. `tests/admission_spec.lua` fails with `module 'straps.contextual_targets' not found`. `tests/toggle_spec.lua` fails its CSV source case for the same reason. Run the specs against a current Straps checkout with `STRAPS_ROOT=/path/to/straps`; all fourteen pass there.

`nix flake check --no-write-lock-file path:.` runs the same specs with the flake's Straps input, so it fails for the same reason until `flake.lock` moves to a Straps revision that has `straps.tabular` and `straps.contextual_targets`.

## Documentation

Behavior changes go in `doc/straps-chartifier.txt` in the same change. Change `README.md` only when the change alters the pitch, the requirements, the install steps, the quick start, the headline features or a data disclosure; the README holds no full option reference, limits or edge cases. `tests/tool_spec.lua` checks that the `*straps-chartifier-height*` entry in the help file names exactly the chart kinds whose output depends on `height`.
