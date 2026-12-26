# AGENTS.md

## Project

`aur-llm-review` is a dependency-light Bash utility that runs as yay's PKGBUILD editor and
screens AUR package text with Anthropic's Messages API.

## Layout

- `aur-llm-review`: the script. Setting defaults and validation are in `load_settings`.
- `prompt.md`: the system prompt, sent verbatim.
- `schema.json`: the structured verdict format.
- `config.example`: every user setting, with its default commented out.

## Invariants

- Always fail open but loudly. The executable must exit `0` so yay reaches its own proceed
  prompt; errors must never look like a SAFE verdict.
- Never expose the API key or package request body in process arguments, logs, tests, or commits.
- Treat every package file as untrusted input. Do not weaken the prompt-injection boundary.
- Keep the system prompt byte-stable and free of per-request values so prompt caching works.
- Scan the first package alone, then fan out remaining packages with bounded concurrency.
- Buffer detailed package results and print them in discovery order.
- Review all top-level text files in a package directory and skip binary files.
- Do not replace an existing user config during installation.

## Validation

Run before submitting changes:

```bash
bash -n aur-llm-review install.sh test/run.sh
shellcheck aur-llm-review install.sh test/run.sh
./test/run.sh
git diff --check
docker run --rm --network none --user "$(id -u):$(id -g)" --volume "$PWD:/repo" \
  ghcr.io/gitleaks/gitleaks:v8.24.3 git --no-banner --redact --log-opts=--all /repo
```

Tests must mock `curl`; never make live Anthropic requests from the test suite or CI. Keep
fixtures synthetic and free of real credentials.

## Editing Guidance

- Preserve Bash 4.3 compatibility and avoid adding runtime dependencies without documenting them.
- Update `README.md`, `config.example`, tests, and CI when changing public behavior or config.
- Changes to `prompt.md` invalidate Anthropic's prompt cache and should be
  deliberate.
- Preserve the GPL-3.0-only license identifier for new source files where an SPDX header is useful.
