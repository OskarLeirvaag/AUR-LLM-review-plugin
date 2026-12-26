# aur-llm-review

`aur-llm-review` screens AUR package files with Claude before `yay` builds or installs them.
It is designed to catch supply-chain attacks hidden in `PKGBUILD` files, pacman install
scriptlets, hooks, helper scripts, and other package sidecars.

The tool hooks into yay's normal edit menu. It prints a structured `SAFE`, `SUSPICIOUS`, or
`MALICIOUS` verdict, then leaves the final decision at yay's own confirmation prompt.

> [!WARNING]
> This is a screening layer, not a guarantee. LLMs can miss malicious behavior or produce false
> positives. Continue reviewing package diffs and abort when anything is unclear.

## How It Works

```text
yay -S some-aur-package
  -> yay clones the target and its AUR dependencies
  -> aur-llm-review collects each package's top-level text files
  -> Claude returns a structured verdict and grounded findings
  -> yay asks whether to proceed
```

The first package is scanned alone to warm Anthropic's prompt cache. Remaining packages are
scanned concurrently while detailed results remain ordered. The reviewer is especially strict
about install-time network access, JavaScript package managers in pacman scriptlets or hooks,
secret access, obfuscation, persistence, and unrelated privilege changes.

## Requirements

- Arch Linux or another environment where you manually review AUR package files
- Bash 4.3 or newer
- `curl`, `jq`, and standard GNU userland tools
- `yay` for automatic edit-menu integration
- An Anthropic API key with access to the configured Claude model

## Install

```bash
git clone <repository-url>
cd aur-llm-review
./install.sh
${EDITOR:-vi} "${XDG_CONFIG_HOME:-$HOME/.config}/aur-llm-review/config"
```

The installer:

- links the script to `${AUR_LLM_REVIEW_BIN_DIR:-$HOME/.local/bin}/aur-llm-review`;
- creates a mode-`600` config without replacing an existing one; and
- updates `${XDG_CONFIG_HOME:-$HOME/.config}/yay/config.json` directly, without starting a yay
  transaction.

Run `yay -S <aur-package>` normally after adding the API key.

## Manual Use

```bash
aur-llm-review ~/.cache/yay/<package>
aur-llm-review ./PKGBUILD
AUR_LLM_REVIEW_DEBUG=1 aur-llm-review ./PKGBUILD
```

Given a package directory or any file inside one, the tool reviews every top-level text file in
that package directory. Binary payloads are skipped. Each text file is capped at 256 KiB by
default.

## Configuration

Configuration is sourced from
`${AUR_LLM_REVIEW_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/aur-llm-review/config}`.
Keep it mode `600`.

| Variable | Default | Meaning |
| --- | --- | --- |
| `ANTHROPIC_API_KEY` | required | Anthropic API key |
| `MODEL` | `claude-opus-5-6` | Claude model ID |
| `EFFORT` | `high` | Thinking effort: `low`, `medium`, `high`, `xhigh` or `max` |
| `WEB_SEARCH` | `1` | Allow up to three source-verification searches |
| `PARALLEL` | `4` | Concurrent scans after the first cache-warming scan |
| `MAX_FILE_BYTES` | `262144` | Per-file content limit |
| `MAX_TOKENS` | `16000` | Output limit per request, including thinking |
| `REQUEST_TIMEOUT` | `300` | Seconds to wait for each API request |

Only the API key is required. Settings you leave out follow the tool's defaults, including after
an update.

`MODEL` accepts any Claude model ID that supports adaptive thinking and structured output, so new
models need no code change. An ID the API does not know is reported as a failed scan. Claude Opus
5.6 requires 30-day data retention; organizations with zero data retention should use
`claude-opus-5-5`. `claude-sonnet-4-6` is a lower-cost alternative.

On Opus 5.x, safety classifiers can decline a review of malware-like text. The tool then lets
Anthropic retry it on a recommended fallback model and notes which model answered. If the review
is still declined, the scan is reported as failed.

Web search must also be enabled for the organization in the Anthropic Console.
Anthropic documents citations as incompatible with structured JSON output; if a searched request
hits that incompatibility or the selected model does not support web search, the tool reports it
and retries that package without web search.

## Changing What It Looks For

- `prompt.md` holds the review instructions sent to Claude. Edit it to add indicators or change
  how strict the verdicts are. Keep the untrusted-input section, which defends against prompt
  injection.
- `schema.json` defines the verdict format. The script reads `verdict`, `summary` and `findings`,
  so renaming those also needs a change in `aur-llm-review`.

Both files must stay beside the script; the installed command is a link back to this directory.
Edits apply on the next run.

## Security And Privacy

- Package text is sent to Anthropic for analysis. With `WEB_SEARCH=1`, Claude may also send
  package-related queries to Anthropic's web-search service.
- The API key and request body are written only to mode-`600` temporary files and do not appear
  in curl's process arguments.
- Package text is explicitly treated as untrusted data in the system prompt. Prompt injection is
  still an LLM risk.
- Failures are **open but loud**: the script always exits successfully as yay's editor, but
  clearly reports failed scans so yay can still reach its own confirmation prompt.
- The first request may write the stable system prompt to Anthropic's prompt cache. Later package
  requests can read it, reducing latency and cost.

## Development

```bash
bash -n aur-llm-review install.sh test/run.sh
shellcheck aur-llm-review install.sh test/run.sh
./test/run.sh
git diff --check
```

Tests use a mocked `curl` and never call Anthropic. See `AGENTS.md` for project invariants.

## Troubleshooting

- `LLM scan FAILED: no config`: run `./install.sh` or set `AUR_LLM_REVIEW_CONFIG`.
- `ANTHROPIC_API_KEY not set`: edit the generated config and replace the placeholder.
- Web-search API error: enable web search in the Anthropic Console or set `WEB_SEARCH=0`.
- Missing sidecar in a scan: run with `AUR_LLM_REVIEW_DEBUG=1`; binary files are intentionally
  skipped.

## Uninstall

Disable yay's edit menu in `${XDG_CONFIG_HOME:-$HOME/.config}/yay/config.json`, then remove the
link and optional config:

```bash
rm "${AUR_LLM_REVIEW_BIN_DIR:-$HOME/.local/bin}/aur-llm-review"
rm -r "${XDG_CONFIG_HOME:-$HOME/.config}/aur-llm-review"
```

## License

GPL-3.0-only. See `LICENSE`.
