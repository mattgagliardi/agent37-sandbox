#!/bin/sh
# Offline tests for the recipe's lifecycle steps. curl, ssh and agent37 are
# stubs and HOME is temporary, so nothing reaches Agent37 or spends money.
#
# Usage: sh tests/recipe.test.sh [recipe.json]
# Needs node, only to read the commands out of the JSON.
set -u

root=$(cd "$(dirname "$0")/.." && pwd) || exit 1
recipe=${1:-$root/recipes/claude-code.json}
work=$(mktemp -d "${TMPDIR:-/tmp}/recipe-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
trap 'exit 1' INT TERM
mkdir "$work/bin" "$work/home" "$work/repo" "$work/tmp" || exit 1

for tool in curl ssh agent37; do
  printf '#!/bin/sh\necho "%s $*" >>"$STUB_LOG"\n' "$tool" >"$work/bin/$tool"
  chmod +x "$work/bin/$tool"
done

failures=0
fail() {
  echo "FAIL: $*" >&2
  failures=$((failures + 1))
}

# Runs a command the way Orca does, with a clean environment so that no real
# credential or setting from the caller is visible.
run() {
  : >"$work/calls"
  (cd "$work/repo" && env -i \
    HOME="$work/home" \
    PATH="$work/bin:/usr/bin:/bin" \
    TMPDIR="$work/tmp" \
    STUB_LOG="$work/calls" \
    AGENT37_API_KEY=fake-key-for-tests \
    ORCA_VM_INSTANCE_ID=orca-00000000-0000-0000-0000-000000000000 \
    /bin/sh -c "$1" </dev/null >"$work/out" 2>"$work/err")
}

# The other tests mean nothing unless the stubs are what a step finds.
run 'curl a; ssh b; agent37 c'
if [ "$(cat "$work/calls")" != "$(printf 'curl a\nssh b\nagent37 c')" ]; then
  echo "FAIL: stubs are not being used; no step was run" >&2
  exit 1
fi

for step in create suspend resume destroy; do
  if ! command=$(node -e '
    const [file, step] = process.argv.slice(1)
    const value = JSON.parse(require("fs").readFileSync(file, "utf8"))[step]
    if (typeof value !== "string" || !value.trim()) process.exit(1)
    process.stdout.write(value)
  ' "$recipe" "$step"); then
    fail "$step: no command in $recipe"
    continue
  fi

  # dash, where installed, is stricter about POSIX than macOS sh.
  syntax_ok=true
  for shell in sh dash; do
    command -v "$shell" >/dev/null 2>&1 || continue
    if ! printf '%s\n' "$command" | "$shell" -n; then
      fail "$step: $shell -n rejects the command"
      syntax_ok=false
    fi
  done
  [ "$syntax_ok" = true ] || continue

  # Placeholder behavior. Replace each step's checks as it is implemented.
  run "$command" && fail "$step: exited 0, expected a failure"
  grep -q "$step is not implemented yet" "$work/err" ||
    fail "$step: unexpected message: $(cat "$work/err")"
  [ ! -s "$work/calls" ] || fail "$step: called $(cat "$work/calls")"
done

if [ "$failures" -ne 0 ]; then
  echo "$failures failure(s)" >&2
  exit 1
fi
echo "All recipe tests passed."
