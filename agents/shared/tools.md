## Tools

Prefer `rg` over grep, `fd` over find, `bat` over cat, `eza` over ls, `dust` over du, `bunx` over npx, `uv run` over `python`, and `gh` for anything on GitHub. Use `jq` for JSON. List directories with `eza <path>`; add `-la` only when metadata is needed, and avoid `--tree`, `-R`, and `--git` unless asked.

`nu` is not on PATH by design: `.nu` scripts carry a `nix shell` shebang or a store path, so execute them directly instead of checking for `nu`.
