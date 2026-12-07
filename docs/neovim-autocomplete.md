# Neovim autocomplete (minuet + Ollama)

Status: 2026-12-07. Copilot was removed from the shared Neovim config and replaced with local fill-in-the-middle completion.

## Path

| Piece | Location |
|---|---|
| Setup | `.vimrc` `require('minuet').setup(...)` |
| Plugin | `nixos/home-cli.nix`, pinned `milanglacier/minuet-ai.nvim` rev `77d93ae9a84246be5b368251952cd03278dc557d` |
| Provider | `openai_fim_compatible`, endpoint `http://office:11434/v1/completions` |
| Model | the local `qwen2.5-coder:7b-base` tag served by Ollama |
| Accept | `<C-J>` in insert mode |

The plugin is built with `doCheck = false`: nixpkgs' Neovim require-check loads every module before `minuet.setup()` populates the config, so the backend modules fail the check on a nil config. This skips only the build-time check.

## Why direct Ollama, not LiteLLM

LiteLLM v1.106.6 (`ghcr.io/berriai/litellm:v1.106.6`) exposes `/v1/completions`, but its Ollama provider drops the FIM `suffix`:

- `litellm/llms/ollama/completion/transformation.py` supported params omit `suffix`.
- `litellm/utils.py` removes unsupported params when `drop_params` is true; the gateway sets `drop_params: true`.
- `transform_request` sends `model`, `prompt`, `options`, and `stream`; there is no top-level `suffix`.
- The Ollama docs claim FIM support, but the example passes only `prompt`.

Result: a LiteLLM-routed request is ordinary text continuation, not FIM. Direct Ollama preserves `prompt` + `suffix` and was verified to return `total += n`. To revisit, LiteLLM needs an upstream patch (or a release that forwards suffix) and the gateway image needs a bump.

## Tailscale naming

`office` resolves to `127.0.0.2` from `/etc/hosts` on office, so the local editor test is loopback, not Tailscale. The Tailscale address is `100.64.0.3`, Ollama listens on `*:11434`, and `http://100.64.0.3:11434/api/version` returns `0.40.18`. Remote clients need `office` from MagicDNS (or the IP) and an ACL permitting 11434.

## Ghost-text dashes

`set list` plus `listchars=trail:-` renders the eight indentation spaces on an otherwise empty line as eight `-` characters while minuet's completion is virtual text. Accepting the completion turns them into real leading spaces. This is cosmetic.

## Remote hosts

`nixos/home-remote.nix` installs a smaller plugin set but sources the same `.vimrc`. The Lua block already aborts at `require'cmp'` there; see card 2330. The minuet setup is also unguarded, so once that card is fixed, minuet must be guarded (`pcall(require, 'minuet')`) or installed on those hosts.
