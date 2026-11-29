#!/bin/bash
# fail-on decides the job exit. The result output stays the check exit code.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
fail() {
  echo "FAIL $*" >&2
  exit 1
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
bin="${work}/bin"
mkdir -p "$bin"
cat > "${bin}/stageproof" << 'EOF'
#!/bin/sh
if [ "$1" = "comment" ]; then
  exit 0
fi
printf 'comment body\n' > stageproof-comment.md
exit "${STAGEPROOF_STUB_CODE}"
EOF
chmod 755 "${bin}/stageproof"

run_one() {
  local code="$1"
  local mode="$2"
  local out="${work}/out-${code}-${mode}"
  local err="${work}/err-${code}-${mode}"
  local summary="${work}/summary-${code}-${mode}"
  local ghout="${work}/ghout-${code}-${mode}"
  : > "$summary"
  : > "$ghout"
  set +e
  (
    cd "$work"
    PATH="${bin}:${PATH}" \
      GITHUB_BASE_REF=main \
      STAGEPROOF_CURRENT_K8S=1.35 \
      STAGEPROOF_COMMENT=true \
      STAGEPROOF_FAIL_ON="$mode" \
      STAGEPROOF_STUB_CODE="$code" \
      GITHUB_STEP_SUMMARY="$summary" \
      GITHUB_OUTPUT="$ghout" \
      bash "$root/scripts/check.sh" >"$out" 2>"$err"
  )
  local got=$?
  set -e
  printf '%s\n' "$got"
}

expect() {
  local code="$1"
  local mode="$2"
  local want="$3"
  local got
  got=$(run_one "$code" "$mode")
  local ghout="${work}/ghout-${code}-${mode}"
  local err="${work}/err-${code}-${mode}"
  local summary="${work}/summary-${code}-${mode}"
  if [ "$got" != "$want" ]; then
    fail "code ${code} fail-on ${mode}: exit ${got}, want ${want}"
  fi
  if ! grep -qx "result=${code}" "$ghout"; then
    fail "code ${code} fail-on ${mode}: GITHUB_OUTPUT is $(cat "$ghout")"
  fi
  if ! grep -q 'comment body' "$summary"; then
    fail "code ${code} fail-on ${mode}: step summary missing the comment"
  fi
  if [ "$mode" = "blocked" ] && [ "$code" = "2" ]; then
    if ! grep -q 'NOT CHECKED (exit 2) ignored because fail-on=blocked' "$err"; then
      fail "blocked exit 2 did not print the notice"
    fi
  fi
}

expect 0 all 0
expect 1 all 1
expect 2 all 2
expect 0 blocked 0
expect 1 blocked 1
expect 2 blocked 0
expect 0 never 0
expect 1 never 0
expect 2 never 0

set +e
(
  cd "$work"
  rm -f stageproof-comment.md
  PATH="${bin}:${PATH}" \
    GITHUB_BASE_REF=main \
    STAGEPROOF_CURRENT_K8S=1.35 \
    STAGEPROOF_FAIL_ON=sometimes \
    STAGEPROOF_STUB_CODE=1 \
    bash "$root/scripts/check.sh" >/tmp/sp-fail-on-out 2>/tmp/sp-fail-on-err
)
bad=$?
set -e
if [ "$bad" -ne 2 ]; then
  fail "invalid fail-on exited ${bad}"
fi
if [ -f "${work}/stageproof-comment.md" ]; then
  fail "invalid fail-on ran the binary"
fi

echo "fail-on checks passed"
