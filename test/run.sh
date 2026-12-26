#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/aur-llm-review-test.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

PASS=0
FAIL=0

pass() { printf 'ok - %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf 'not ok - %s\n' "$1" >&2; FAIL=$((FAIL + 1)); }
assert_contains() {
  local file=$1 text=$2 name=$3
  if grep -Fq "$text" "$file"; then pass "$name"; else fail "$name"; fi
}
assert_not_contains() {
  local file=$1 text=$2 name=$3
  if grep -Fq "$text" "$file"; then fail "$name"; else pass "$name"; fi
}
assert_eq() {
  local got=$1 want=$2 name=$3
  if [ "$got" = "$want" ]; then pass "$name"; else fail "$name (got '$got', want '$want')"; fi
}

setup_case() {
  CASE_DIR="$TMP/case.$RANDOM.$RANDOM"
  HOME="$CASE_DIR/home"
  XDG_CONFIG_HOME="$HOME/.config"
  MOCK_BIN="$CASE_DIR/bin"
  PACKAGE="$CASE_DIR/package"
  mkdir -p "$XDG_CONFIG_HOME/aur-llm-review" "$MOCK_BIN" "$PACKAGE"
  cat >"$XDG_CONFIG_HOME/aur-llm-review/config" <<'EOF'
ANTHROPIC_API_KEY=TEST_SECRET_DO_NOT_USE
MODEL=claude-opus-5-6
WEB_SEARCH=0
PARALLEL=2
EOF
  cat >"$PACKAGE/PKGBUILD" <<'EOF'
pkgname=test-package
pkgver=1
package() { install -Dm755 helper.sh "$pkgdir/usr/bin/helper"; }
EOF
  cat >"$PACKAGE/helper.sh" <<'EOF'
#!/bin/sh
echo PACKAGE_MARKER_DO_NOT_EXECUTE
EOF
  printf '[Unit]\nDescription=Test\n' >"$PACKAGE/test.service"
  printf '\000\001\002binary PACKAGE_MARKER_BINARY' >"$PACKAGE/payload.bin"
  : >"$CASE_DIR/curl.calls"
  cat >"$MOCK_BIN/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
: "${MOCK_CALLS:?}"
printf 'call\n' >>"$MOCK_CALLS"
for arg in "$@"; do
  case "$arg" in
    *TEST_SECRET_DO_NOT_USE*|*PACKAGE_MARKER_DO_NOT_EXECUTE*)
      printf 'secret or package content leaked into curl arguments: %s\n' "$arg" >&2
      exit 91
      ;;
    @*.json) BODY_FILE=${arg#@} ;;
  esac
done
if [ -n "${MOCK_CAPTURE:-}" ]; then cp "$BODY_FILE" "$MOCK_CAPTURE"; fi
mode="${MOCK_MODE:-safe}"
call_number=$(wc -l <"$MOCK_CALLS")
if [ "$mode" = fallback ] && jq -e '.tools | length > 0' "$BODY_FILE" >/dev/null 2>&1; then
  jq -n '{type:"error",error:{message:"Citations are incompatible with output_config structured JSON"}}'
  exit 0
fi
if { [ "$mode" = pause ] && [ "$call_number" -eq 1 ]; } || [ "$mode" = pause_forever ]; then
  jq -n '{stop_reason:"pause_turn",content:[{type:"server_tool_use",id:"test",name:"web_search",input:{query:"test"}}],usage:{}}'
  exit 0
fi
if [ "$mode" = malformed ]; then
  printf 'not-json'
  exit 0
fi
if [ "$mode" = refusal ]; then
  jq -n '{stop_reason:"refusal",content:[{type:"text",text:"refused"}],usage:{}}'
  exit 0
fi
if [ "$mode" = schema_failed ]; then
  jq -n '{stop_reason:"schema_enforcement_failed",content:[{type:"text",text:"{\"verdict\":\"SAFE\""}],usage:{}}'
  exit 0
fi
if [ "$mode" = max_tokens ]; then
  jq -n '{stop_reason:"max_tokens",content:[{type:"text",text:"partial"}],usage:{}}'
  exit 0
fi
verdict_word="${MOCK_VERDICT:-SAFE}"
verdict=$(jq -nc --arg verdict "$verdict_word" '{
  verdict:$verdict,
  summary:"Synthetic package verdict.",
  findings:[{severity:"info",file:"PKGBUILD",detail:"Synthetic fixture."}]
}')
jq -n --arg text "$verdict" --arg model "${MOCK_SERVED_MODEL:-}" --arg preamble "${MOCK_PREAMBLE:-}" '
(if $model == "" then {} else {model:$model} end) + {
  stop_reason:"end_turn",
  content:((if $preamble == "" then [] else [{type:"text",text:$preamble}] end) + [{type:"text",text:$text}]),
  usage:{input_tokens:10,cache_creation_input_tokens:20,cache_read_input_tokens:0,output_tokens:5}
}'
EOF
  chmod +x "$MOCK_BIN/curl"
  export HOME XDG_CONFIG_HOME MOCK_BIN PACKAGE
  export PATH="$MOCK_BIN:/usr/bin:/bin"
  export MOCK_CALLS="$CASE_DIR/curl.calls"
  unset MOCK_MODE MOCK_SERVED_MODEL MOCK_PREAMBLE MOCK_CAPTURE MOCK_VERDICT AUR_LLM_REVIEW_DEBUG MAX_FILE_BYTES
}

run_review() {
  local out=$1
  shift
  "$ROOT/aur-llm-review" "$@" >"$out" 2>&1
}

setup_case
export AUR_LLM_REVIEW_DEBUG=1
run_review "$CASE_DIR/out" "$PACKAGE/PKGBUILD"
assert_contains "$CASE_DIR/out" "$PACKAGE/helper.sh" "collects helper scripts beside PKGBUILD"
assert_contains "$CASE_DIR/out" "$PACKAGE/test.service" "collects non-script text sidecars"
assert_not_contains "$CASE_DIR/out" "$PACKAGE/payload.bin" "skips binary sidecars"
assert_contains "$CASE_DIR/out" "[SAFE] package" "renders a structured SAFE verdict"
assert_eq "$(wc -l <"$MOCK_CALLS")" "1" "makes one API request for one package"
pass "keeps API key and package content out of curl arguments"

setup_case
sed -i 's/WEB_SEARCH=0/WEB_SEARCH=1/' "$XDG_CONFIG_HOME/aur-llm-review/config"
export MOCK_MODE=fallback
run_review "$CASE_DIR/out" "$PACKAGE"
assert_contains "$CASE_DIR/out" "retrying without web search" "reports structured-output web-search fallback"
assert_contains "$CASE_DIR/out" "[SAFE] package" "fallback produces a verdict"
assert_eq "$(wc -l <"$MOCK_CALLS")" "2" "fallback retries exactly once"

setup_case
export MOCK_MODE=pause
run_review "$CASE_DIR/out" "$PACKAGE"
assert_contains "$CASE_DIR/out" "[SAFE] package" "continues after pause_turn"
assert_eq "$(wc -l <"$MOCK_CALLS")" "2" "pause_turn resends the conversation"

setup_case
export MOCK_MODE=pause_forever
run_review "$CASE_DIR/out" "$PACKAGE"
assert_contains "$CASE_DIR/out" "exceeded 5 continuations" "bounds pause_turn continuations"
assert_contains "$CASE_DIR/out" "One or more scans failed" "exhausted continuations fail open loudly"

setup_case
export MOCK_VERDICT=SUSPICIOUS
run_review "$CASE_DIR/out" "$PACKAGE"
assert_contains "$CASE_DIR/out" "[SUSPICIOUS] package" "renders a SUSPICIOUS verdict"
assert_contains "$CASE_DIR/out" "NON-SAFE verdict above" "highlights non-safe verdicts"

setup_case
export MOCK_VERDICT=MALICIOUS
run_review "$CASE_DIR/out" "$PACKAGE"
assert_contains "$CASE_DIR/out" "[MALICIOUS] package" "renders a MALICIOUS verdict"
assert_contains "$CASE_DIR/out" "NON-SAFE verdict above" "highlights malicious verdicts"

setup_case
export MOCK_MODE=malformed
run_review "$CASE_DIR/out" "$PACKAGE"
assert_contains "$CASE_DIR/out" "API returned invalid JSON" "rejects malformed API JSON"
assert_contains "$CASE_DIR/out" "One or more scans failed" "malformed API response fails open loudly"

setup_case
export MOCK_MODE=refusal
run_review "$CASE_DIR/out" "$PACKAGE"
assert_contains "$CASE_DIR/out" "API refused the security review" "handles API refusals"
assert_contains "$CASE_DIR/out" "One or more scans failed" "refusal fails open loudly"

setup_case
export MOCK_MODE=schema_failed
run_review "$CASE_DIR/out" "$PACKAGE"
assert_contains "$CASE_DIR/out" "did not match the verdict schema" "handles schema enforcement failures"
assert_not_contains "$CASE_DIR/out" "[SAFE]" "schema failure never renders as SAFE"
assert_contains "$CASE_DIR/out" "One or more scans failed" "schema failure fails open loudly"

setup_case
export MOCK_PREAMBLE="Checking the upstream source first."
run_review "$CASE_DIR/out" "$PACKAGE"
assert_contains "$CASE_DIR/out" "[SAFE] package" "reads the verdict from the last text block"

setup_case
export MOCK_CAPTURE="$CASE_DIR/request.json" MOCK_SERVED_MODEL=claude-opus-4-8
run_review "$CASE_DIR/out" "$PACKAGE"
assert_eq "$(jq -r '.model + " " + .fallbacks' "$MOCK_CAPTURE")" "claude-opus-5-6 default" "Opus 5.x requests opt into refusal fallbacks"
assert_contains "$CASE_DIR/out" "claude-opus-4-8 answered instead of claude-opus-5-6" "reports a fallback model"

setup_case
sed -i '/^MODEL=/d' "$XDG_CONFIG_HOME/aur-llm-review/config"
run_review "$CASE_DIR/out" "$PACKAGE"
assert_contains "$CASE_DIR/out" "[SAFE] package" "built-in default model is accepted"

setup_case
sed -i 's/^MODEL=.*/MODEL=claude-sonnet-4-6/' "$XDG_CONFIG_HOME/aur-llm-review/config"
export MOCK_CAPTURE="$CASE_DIR/request.json"
run_review "$CASE_DIR/out" "$PACKAGE"
assert_eq "$(jq 'has("fallbacks")' "$MOCK_CAPTURE")" "false" "older models do not send fallbacks"

setup_case
export MOCK_MODE=max_tokens
run_review "$CASE_DIR/out" "$PACKAGE"
assert_contains "$CASE_DIR/out" "output-token limit" "handles truncated API output"
assert_contains "$CASE_DIR/out" "One or more scans failed" "token-limit response fails open loudly"

setup_case
export MAX_FILE_BYTES=20
export MOCK_CAPTURE="$CASE_DIR/request.json"
run_review "$CASE_DIR/out" "$PACKAGE"
assert_contains "$MOCK_CAPTURE" "[truncated: file is" "marks oversized text as truncated"

setup_case
sed -i 's/claude-opus-5-6/unsupported-model/' "$XDG_CONFIG_HOME/aur-llm-review/config"
run_review "$CASE_DIR/out" "$PACKAGE"
assert_contains "$CASE_DIR/out" "unsupported MODEL" "rejects incompatible model configuration"
assert_eq "$(wc -l <"$MOCK_CALLS")" "0" "unsupported model makes no API request"

setup_case
printf 'EFFORT=extreme\n' >>"$XDG_CONFIG_HOME/aur-llm-review/config"
run_review "$CASE_DIR/out" "$PACKAGE"
assert_contains "$CASE_DIR/out" "EFFORT must be" "validates effort"
assert_eq "$(wc -l <"$MOCK_CALLS")" "0" "invalid effort makes no API request"

setup_case
printf 'EFFORT=low\nMAX_TOKENS=9000\nMODEL=claude-future-9\n' >>"$XDG_CONFIG_HOME/aur-llm-review/config"
export MOCK_CAPTURE="$CASE_DIR/request.json"
run_review "$CASE_DIR/out" "$PACKAGE"
assert_eq "$(jq -r '"\(.model) \(.output_config.effort) \(.max_tokens)"' "$MOCK_CAPTURE")" \
  "claude-future-9 low 9000" "config settings reach the request"

setup_case
sed 's/PASTE-KEY-HERE/TEST_SECRET_DO_NOT_USE/' "$ROOT/config.example" >"$XDG_CONFIG_HOME/aur-llm-review/config"
export MOCK_CAPTURE="$CASE_DIR/default.json"
run_review "$CASE_DIR/out" "$PACKAGE"
sed 's/PASTE-KEY-HERE/TEST_SECRET_DO_NOT_USE/; s/^#\([A-Z_]*=\)/\1/' "$ROOT/config.example" \
  >"$XDG_CONFIG_HOME/aur-llm-review/config"
export MOCK_CAPTURE="$CASE_DIR/example.json"
run_review "$CASE_DIR/out" "$PACKAGE"
if cmp -s "$CASE_DIR/default.json" "$CASE_DIR/example.json"; then
  pass "config.example shows the real request defaults"
else
  fail "config.example shows the real request defaults"
fi

setup_case
ln -s "$ROOT/aur-llm-review" "$CASE_DIR/linked"
"$CASE_DIR/linked" "$PACKAGE" >"$CASE_DIR/out" 2>&1
assert_contains "$CASE_DIR/out" "[SAFE] package" "finds prompt and schema through the installed link"

setup_case
cp "$ROOT/aur-llm-review" "$CASE_DIR/copied"
"$CASE_DIR/copied" "$PACKAGE" >"$CASE_DIR/out" 2>&1
assert_contains "$CASE_DIR/out" "missing prompt file" "missing prompt fails open loudly"
assert_eq "$(wc -l <"$MOCK_CALLS")" "0" "missing prompt makes no API request"

setup_case
sed -i 's/PARALLEL=2/PARALLEL=zero/' "$XDG_CONFIG_HOME/aur-llm-review/config"
run_review "$CASE_DIR/out" "$PACKAGE"
assert_contains "$CASE_DIR/out" "PARALLEL must be a positive integer" "validates concurrency configuration"
assert_not_contains "$CASE_DIR/out" "command not found" "early fail-open path has no undefined helper calls"
assert_eq "$(wc -l <"$MOCK_CALLS")" "0" "invalid configuration makes no API request"

setup_case
printf 'existing-secret\n' >"$XDG_CONFIG_HOME/aur-llm-review/config"
mkdir -p "$XDG_CONFIG_HOME/yay"
printf '{"keep":"value"}\n' >"$XDG_CONFIG_HOME/yay/config.json"
cat >"$MOCK_BIN/yay" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$MOCK_BIN/yay"
AUR_LLM_REVIEW_BIN_DIR="$HOME/custom-bin" "$ROOT/install.sh" >"$CASE_DIR/install.out"
assert_eq "$(cat "$XDG_CONFIG_HOME/aur-llm-review/config")" "existing-secret" "installer preserves existing config"
assert_eq "$(stat -c %a "$XDG_CONFIG_HOME/aur-llm-review/config")" "600" "installer secures existing config permissions"
assert_eq "$(jq -r '.keep' "$XDG_CONFIG_HOME/yay/config.json")" "value" "installer preserves unrelated yay settings"
assert_eq "$(jq -r '.editor' "$XDG_CONFIG_HOME/yay/config.json")" "$HOME/custom-bin/aur-llm-review" "installer configures portable editor path"
if [ -L "$HOME/custom-bin/aur-llm-review" ]; then pass "installer creates executable link"; else fail "installer creates executable link"; fi

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
