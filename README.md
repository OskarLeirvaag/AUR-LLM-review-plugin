# aur-llm-review

Automatic LLM screening of AUR build files (`PKGBUILD`, `*.install`, `*.hook`) **before** they
are built or installed. Built in response to the *Atomic Arch* AUR supply-chain campaign, which
hides a credential stealer in pacman install scriptlets that invoke a JS package manager.

It hooks into `yay`'s native PKGBUILD edit-menu, so it runs **on every AUR install with nothing
to remember** — even when you just type `yay -S <pkg>`. Each package's build files are sent to
the Claude API, which returns a structured `SAFE` / `SUSPICIOUS` / `MALICIOUS` verdict with
findings. You still decide at yay's normal `Proceed? [Y/n]` prompt.

## How it works

```
yay -S some-aur-pkg
  └─ yay clones build files (target + AUR deps) into ~/.cache/yay/<pkg>/
  └─ yay's edit-menu runs aur-llm-review with those files   (answeredit=All ⇒ automatic)
        └─ pkg 1 scanned alone (warms the prompt cache)
        └─ pkgs 2..N scanned in parallel (read the warm cache)
        └─ structured verdict + findings printed per package, in order
  └─ yay: "Proceed with installation? [Y/n]"   ← your abort point
```

### Parallelism + caching (why package 1 runs alone)

A yay transaction often pulls several AUR dependencies. Scanning them sequentially is slow, but
firing them all at once is *worse for cost*: a prompt-cache entry isn't readable until the first
request completes, so N simultaneous identical-prefix requests are all cache **misses** (each
pays the 1.25× write). So the tool scans package 1 by itself first — that one write warms the
cache — then fans out the rest up to `PARALLEL` at a time, all reading the warm prefix (~0.1×,
and faster). Output is buffered per package and printed in discovery order, never interleaved.

### API usage (why it's not a naive call)

- **Model:** `claude-opus-4-8` by default (config-swappable to `claude-sonnet-4-6` /
  `claude-haiku-4-5`). Adaptive thinking + `effort: high` for security-sensitive analysis.
- **Structured outputs** (`output_config.format`, JSON schema): the verdict is guaranteed
  parseable JSON — no fragile text scraping.
- **Prompt caching:** the system prompt is a large, byte-stable threat-intel document
  (> the 4096-token cache minimum for Opus 4.8). In a multi-package transaction the first
  package writes the cache and the rest read it (~0.1× cost, faster). Nothing volatile
  (dates, package names) is in the cached prefix.
- **Web search server tool** (`web_search_20260209`, optional via `WEB_SEARCH`): lets the
  model verify `source=` URLs against real upstreams and check public reports. `pause_turn`
  is handled with a resend loop.
- **Usage line** per scan (`tokens: in=… cached=… out=…`) so cache hits and cost are visible.

### Safety posture

- **Fail open, loud:** missing key / network / API errors print a warning and exit 0 so yay
  still reaches its own prompt. It never silently passes and never hard-blocks on an outage.
- **Never blocks directly:** the verdict text + yay's `Proceed?` prompt are the control point.

## Install

```sh
./install.sh
$EDITOR ~/.config/aur-llm-review/config   # paste your ANTHROPIC_API_KEY
```

`install.sh` symlinks the script into `~/bin`, seeds the config (if absent), and runs
`yay --editmenu --editor ~/bin/aur-llm-review --answeredit All --save`.

## Manual use

```sh
aur-llm-review ~/.cache/yay/<pkg>     # scan a clone dir
aur-llm-review ./PKGBUILD ./pkg.install
```

Whatever you point it at, it reviews the **whole package**: given a `PKGBUILD` (or any
file), it also harvests the sibling `*.install` scriptlets and `*.hook` files from the same
directory. This matters because yay's edit menu often hands the tool only the `PKGBUILD`, yet
the install scriptlet — which runs at transaction time, often as root — is the highest-risk
file. Run with `AUR_LLM_REVIEW_DEBUG=1` to print exactly which files are sent per package.

## Config (`~/.config/aur-llm-review/config`, chmod 600)

| key                 | default            | meaning                                  |
| ------------------- | ------------------ | ---------------------------------------- |
| `ANTHROPIC_API_KEY` | —                  | required; from console.anthropic.com     |
| `MODEL`             | `claude-opus-4-8`  | also `claude-sonnet-4-6`, `claude-haiku-4-5` |
| `WEB_SEARCH`        | `1`                | `0` = offline, faster, no web tool       |
| `PARALLEL`          | `4`                | max concurrent scans after cache warm-up |

## Limits

A screening layer, not a guarantee — an LLM can miss novel obfuscation. Keep reading yay's
diff view, and keep `checker.sh` for post-hoc IOC scans. Repo (non-AUR) packages are
unaffected; the edit-menu only fires for AUR builds.

## Uninstall

```sh
yay --noeditmenu --save
rm ~/bin/aur-llm-review
```
