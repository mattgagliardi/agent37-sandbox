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

# Stubs. curl answers from STUB_* variables, ssh runs the remote command here
# with a second temporary HOME standing in for the sandbox, and agent37 is a Node
# script like the real one.
cat >"$work/bin/curl" <<'STUB'
#!/bin/sh
method=GET output= body= url=
printf 'curl %s\n' "$*" >>"$STUB_LOG"
while [ $# -gt 0 ]; do
  case $1 in
    -X) method=$2; shift ;;
    -o) output=$2; shift ;;
    -d) body=$2; shift ;;
    -H) [ "$2" != @- ] || cat >>"$STUB_DIR/headers"; shift ;;
    https://*) url=$1 ;;
  esac
  shift
done
[ -n "$output" ] || exit 0
echo "$method" >>"$STUB_DIR/methods"
case $url in
  */sleep)
    if [ "$(grep -c POST "$STUB_DIR/methods")" -le "${STUB_BUSY:-0}" ]; then
      printf '{"error":{"code":"try_again","message":"busy"}}' >"$output"
      printf 409
    else
      printf '%s' "${STUB_SLEEP_BODY:-{\"id\":\"ab12cd34ef\",\"status\":\"sleeping\"\}}" >"$output"
      printf '%s' "${STUB_SLEEP_CODE:-200}"
    fi
    exit 0 ;;
  */start)
    if [ "$(grep -c POST "$STUB_DIR/methods")" -le "${STUB_BUSY:-0}" ]; then
      printf '{"error":{"code":"try_again","message":"busy"}}' >"$output"
      printf 409
    else
      printf '%s' "${STUB_START_BODY:-{\"id\":\"ab12cd34ef\",\"status\":\"running\"\}}" >"$output"
      printf '%s' "${STUB_START_CODE:-200}"
    fi
    exit 0 ;;
esac
case $method in
  POST)
    printf '%s\n' "$body" >>"$STUB_DIR/bodies"
    if [ "$(grep -c POST "$STUB_DIR/methods")" -le "${STUB_LOST:-0}" ]; then exit 28; fi
    printf '%s' "${STUB_POST_BODY:-{\"id\":\"ab12cd34ef\",\"status\":\"running\"\}}" >"$output"
    printf '%s' "${STUB_POST_CODE:-201}" ;;
  GET)
    status=running
    [ "$(grep -c GET "$STUB_DIR/methods")" -gt "${STUB_STARTING:-0}" ] || status=starting
    [ "$(grep -c GET "$STUB_DIR/methods")" -gt 1 ] || status=${STUB_GET_STATUS:-$status}
    printf '{"id":"ab12cd34ef","status":"%s"}' "$status" >"$output"
    printf '%s' "${STUB_GET_CODE:-200}" ;;
  DELETE)
    if [ "$(grep -c DELETE "$STUB_DIR/methods")" -le "${STUB_BUSY:-0}" ]; then
      printf '{"error":{"code":"try_again","message":"busy"}}' >"$output"
      printf 409
    else
      printf '{"id":"ab12cd34ef","deleted":true}' >"$output"
      printf '%s' "${STUB_DELETE_CODE:-200}"
    fi ;;
esac
STUB
cat >"$work/bin/ssh" <<'STUB'
#!/bin/sh
printf 'ssh %s\n' "$*" >>"$STUB_LOG"
while [ $# -gt 0 ]; do
  case $1 in
    -o | -i) shift 2 ;;
    *) break ;;
  esac
done
shift
[ -z "${STUB_SSH_DOWN:-}" ] || exit 255
if [ -n "${STUB_SSH_FAIL:-}" ]; then
  case "$*" in "$STUB_SSH_FAIL"*) echo "stub ssh failure" >&2; exit 1 ;; esac
fi
cd "$STUB_SANDBOX" || exit 1
HOME=$STUB_SANDBOX PATH=${STUB_REMOTE_PATH:-$PATH} exec /bin/sh -c "$*"
STUB
cat >"$work/bin/agent37" <<'STUB'
#!/usr/bin/env node
require("fs").appendFileSync(process.env.STUB_LOG, "agent37 " + process.argv.slice(2).join(" ") + "\n")
STUB
printf '#!/bin/sh\n' >"$work/bin/sleep"
chmod +x "$work/bin/curl" "$work/bin/ssh" "$work/bin/agent37" "$work/bin/sleep"
real_node=$(command -v node) || { echo "node is required to run these tests" >&2; exit 1; }
ln -s "$real_node" "$work/bin/node"
# A sandbox PATH with no node in it.
mkdir "$work/nonode"
for tool in sh git cat mv rm date sed; do
  ln -s "$(command -v "$tool")" "$work/nonode/$tool"
done

failures=0
fail() {
  echo "FAIL: $*" >&2
  failures=$((failures + 1))
}

instance_id=orca-00000000-0000-0000-0000-000000000000

# Runs a command the way Orca does, with a clean environment so that no real
# credential or setting from the caller is visible.
run() {
  : >"$work/calls"
  command_to_run=$1
  shift
  start=$(git -C "$work/repo" rev-parse -q --verify HEAD 2>/dev/null) || start=
  (cd "$work/repo" && env -i \
    HOME="$work/home" \
    PATH="$work/bin:/usr/bin:/bin" \
    TMPDIR="$work/tmp" \
    STUB_LOG="$work/calls" \
    AGENT37_API_KEY=fake-key-for-tests \
    ORCA_VM_INSTANCE_ID="$instance_id" \
    ORCA_RECIPE_RESULT_SCHEMA_VERSION=2 \
    ORCA_REPO_BRANCH=main \
    ORCA_REPO_REF_HEAD="$start" \
    STUB_DIR="$work/stub" \
    STUB_SANDBOX="$work/sandbox" \
    "$@" \
    /bin/sh -c "$command_to_run" <"${stdin_file:-/dev/null}" >"$work/out" 2>"$work/err")
}

# The other tests mean nothing unless the stubs are what a step finds.
mkdir "$work/stub" "$work/sandbox"
run 'curl a; ssh b true; agent37 c'
if [ "$(cat "$work/calls")" != "$(printf 'curl a\nssh b true\nagent37 c')" ]; then
  echo "FAIL: stubs are not being used; no step was run" >&2
  exit 1
fi

# The command for step $1, or a failure.
step_command() {
  node -e '
    const [file, step] = process.argv.slice(1)
    const value = JSON.parse(require("fs").readFileSync(file, "utf8"))[step]
    if (typeof value !== "string" || !value.trim()) process.exit(1)
    process.stdout.write(value)
  ' "$recipe" "$1"
}

node -e '
  const recipe = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"))
  process.exit(recipe.checkoutMode === "provisioned-root" ? 0 : 1)
' "$recipe" || fail 'recipe: checkoutMode is not provisioned-root'

for step in create suspend resume destroy; do
  if ! command=$(step_command "$step"); then
    fail "$step: no command in $recipe"
    continue
  fi

  # dash, where installed, is stricter about POSIX than macOS sh.
  for shell in sh dash; do
    command -v "$shell" >/dev/null 2>&1 || continue
    printf '%s\n' "$command" | "$shell" -n || fail "$step: $shell -n rejects the command"
  done
done

# create

create_command=$(step_command create) || create_command='exit 1'
# Obviously fake, and unlike a real key so the secret scan ignores them.
api_key=fake-key-for-tests
claude_token=fake-claude-token
state=$work/home/.local/state/orca/agent37/$instance_id
repo=$work/repo
sandbox=$work/sandbox
checkout=$sandbox/repo

# A fresh user, repository and sandbox.
reset() {
  rm -rf "$work/home" "$work/repo" "$work/sandbox" "$work/stub" "$work/tmp"
  mkdir -p "$work/home/.ssh" "$repo" "$sandbox" "$work/stub" "$work/tmp"
  : >"$work/home/.ssh/id_ed25519"
  (
    export HOME="$work/home" GIT_CONFIG_NOSYSTEM=1
    cd "$repo" &&
      git init -q . && git symbolic-ref HEAD refs/heads/main &&
      git config user.name 'Test Person' && git config user.email 'test@example.invalid' &&
      echo one >file && git add file && git commit -q -m one &&
      git branch other && git tag v1 &&
      git remote add origin 'https://someone:fake-password@example.invalid/org/repo.git' &&
      git update-ref refs/remotes/origin/main HEAD &&
      git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
  ) || { echo "FAIL: could not make the test repository" >&2; exit 1; }
}

# $1 labels the case; the rest are extra environment variables.
create() {
  label=$1
  shift
  if ! run "$create_command" "$@"; then
    fail "$label: create failed: $(cat "$work/err")"
    return 1
  fi
}

# $1 labels the case, $2 is the expected message; the rest are environment.
refused() {
  label=$1 message=$2
  shift 2
  run "$create_command" "$@" && fail "$label: create succeeded"
  grep -q -- "$message" "$work/err" || fail "$label: unexpected message: $(cat "$work/err")"
  [ ! -s "$work/out" ] || fail "$label: wrote to stdout"
}

no_api_call() {
  [ ! -s "$work/stub/methods" ] || fail "$1: called the API"
}

expect() { # label, actual, expected
  [ "$2" = "$3" ] || fail "$1: got '$2', expected '$3'"
}

# No secret in output, state, process arguments or the request body.
no_secrets() {
  for secret in "$api_key" "$claude_token"; do
    for file in "$work/out" "$work/err" "$work/calls" "$work/stub/bodies" "$state"; do
      [ -f "$file" ] || continue
      ! grep -q -- "$secret" "$file" || fail "$1: a secret is in ${file##*/}"
    done
  done
}

# Prerequisites: each stops before any API call.
reset
mv "$work/bin/agent37" "$work/agent37.off"
refused 'no agent37' 'agent37 CLI'
no_api_call 'no agent37'
mv "$work/agent37.off" "$work/bin/agent37"

reset
refused 'no API key' 'no Agent37 API key' AGENT37_API_KEY=
no_api_call 'no API key'

reset
rm "$work/home/.ssh/id_ed25519"
refused 'no SSH key' 'no SSH key'
no_api_call 'no SSH key'

reset
git -C "$repo" remote remove origin
refused 'no origin' 'no origin remote'
no_api_call 'no origin'

reset
refused 'bad number' 'cpu must be a number' AGENT37_CPU=lots
no_api_call 'bad number'

# What Orca must pass for a provisioned checkout.
reset
refused 'old Orca' 'result schema 2' ORCA_RECIPE_RESULT_SCHEMA_VERSION=1
no_api_call 'old Orca'

reset
refused 'no branch' 'no branch or start commit' ORCA_REPO_BRANCH=
no_api_call 'no branch'

reset
refused 'no start commit' 'no branch or start commit' ORCA_REPO_REF_HEAD=
no_api_call 'no start commit'

reset
refused 'bad branch' 'not a branch name' ORCA_REPO_BRANCH='a..b'
no_api_call 'bad branch'

reset
refused 'unknown commit' 'not in this repository' ORCA_REPO_REF_HEAD=0000000000000000000000000000000000000001
no_api_call 'unknown commit'

reset
loose=$(HOME="$work/home" git -C "$repo" commit-tree -m loose 'HEAD^{tree}')
refused 'commit on no ref' 'no branch or tag has the commit' ORCA_REPO_REF_HEAD="$loose"
no_api_call 'commit on no ref'

# A successful create with defaults and a token from the environment.
reset
mkdir -p "$sandbox/.claude"
echo '{"env":{"KEEP":"1"},"hooks":{"x":1}}' >"$sandbox/.claude/settings.json"
echo '{"keep":true,"projects":{"/elsewhere":{"a":1}}}' >"$sandbox/.claude.json"
if create defaults CLAUDE_CODE_OAUTH_TOKEN="$claude_token"; then
  no_secrets defaults
  expect 'request body' "$(cat "$work/stub/bodies")" \
    "{\"template\":\"agent37-claude-code\",\"name\":\"$instance_id\",\"auto_sleep\":true,\"idle_timeout_seconds\":3600}"
  grep -q "Idempotency-Key: $instance_id" "$work/calls" || fail 'no idempotency key'
  expect 'API key header' "$(cat "$work/stub/headers")" "Authorization: Bearer $api_key"

  node -e '
    const fs = require("fs")
    const [out, home, sandbox] = process.argv.slice(1)
    const r = JSON.parse(fs.readFileSync(out, "utf8"))
    const t = r.connection.target
    const check = (ok, what) => { if (!ok) { console.error("FAIL: result: " + what); process.exitCode = 1 } }
    check(r.schemaVersion === 2 && r.connection.type === "ssh", "version and type")
    check(r.checkoutMode === "provisioned-root", "checkoutMode")
    check(r.connection.projectRoot === sandbox + "/repo", "projectRoot " + r.connection.projectRoot)
    check(t.label && t.host === "ab12cd34ef.agent37.app" && t.port === 22 && t.username === "node", "target")
    check(t.identityFile === home + "/.ssh/id_ed25519" && t.identitiesOnly === true, "identity")
    check(!("jumpHost" in t), "jumpHost set")
    check(r.userData.provider === "agent37" && r.userData.instanceId === "ab12cd34ef", "userData")
    check(r.userData.projectRoot === sandbox + "/repo", "userData projectRoot")
    check(r.userData.user === "node", "userData user")

    const settings = JSON.parse(fs.readFileSync(sandbox + "/.claude/settings.json", "utf8"))
    check(settings.env.CLAUDE_CODE_OAUTH_TOKEN === "fake-claude-token", "token not written")
    check(settings.env.KEEP === "1" && settings.hooks.x === 1, "settings lost keys")
    check((fs.statSync(sandbox + "/.claude/settings.json").mode & 0o777) === 0o600, "settings mode")
    const state = JSON.parse(fs.readFileSync(sandbox + "/.claude.json", "utf8"))
    check(state.hasCompletedOnboarding === true && state.keep === true, "onboarding flags")
    check(state.projects["/elsewhere"].a === 1, "other projects lost")
    for (const folder of [sandbox + "/repo", sandbox + "/orca/workspaces/repo"]) {
      check(state.projects[folder]?.hasTrustDialogAccepted === true, "no trust for " + folder)
    }
  ' "$work/out" "$work/home" "$sandbox" || fail 'result checks'

  # The proxy command uses full paths, so it works with nothing on PATH.
  proxy=$(node -e 'process.stdout.write(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).connection.target.proxyCommand)' "$work/out")
  expect 'proxy command' "$proxy" "$work/bin/node $work/bin/agent37 tunnel ab12cd34ef.agent37.app"
  : >"$work/calls"
  env -i PATH=/nonexistent STUB_LOG="$work/calls" /bin/sh -c "$proxy" || fail 'proxy command did not run'
  expect 'proxy call' "$(cat "$work/calls")" 'agent37 tunnel ab12cd34ef.agent37.app'

  expect 'state file' "$(cat "$state")" \
    "$(printf 'instanceId=ab12cd34ef\nuser=node\nprojectRoot=%s' "$checkout")"
  expect 'branch' "$(git -C "$checkout" symbolic-ref --short HEAD)" main
  expect 'refs' "$(git -C "$checkout" for-each-ref --format='%(refname)' | tr '\n' ' ')" \
    'refs/heads/main refs/heads/other refs/remotes/origin/HEAD refs/remotes/origin/main refs/tags/v1 '
  expect 'files' "$(cat "$checkout/file")" one
  expect 'clean checkout' "$(git -C "$checkout" status --porcelain)" ''
  expect 'upstream' "$(git -C "$checkout" rev-parse --abbrev-ref 'main@{upstream}')" origin/main
  expect 'origin' "$(git -C "$checkout" config remote.origin.url)" 'https://example.invalid/org/repo.git'
  expect 'identity name' "$(git -C "$checkout" config user.name)" 'Test Person'
  expect 'identity email' "$(git -C "$checkout" config user.email)" 'test@example.invalid'
  [ ! -e "$sandbox/.agent37-repo.bundle" ] || fail 'bundle left in the sandbox'
  expect 'temporary files' "$(ls "$work/tmp")" ''
  ! grep -q DELETE "$work/stub/methods" || fail 'deleted a good sandbox'
fi

# Settings from git config, then the environment over it.
reset
for pair in template=snap user=dev cpu=4 memory=8 disk=12 region=eu idleTimeout=600; do
  git -C "$repo" config "agent37.${pair%%=*}" "${pair#*=}"
done
if create 'git config settings'; then
  expect 'git config body' "$(cat "$work/stub/bodies")" \
    "{\"template\":\"snap\",\"name\":\"$instance_id\",\"auto_sleep\":true,\"idle_timeout_seconds\":600,\"resources\":{\"cpu\":4,\"memory\":8,\"disk\":12},\"region\":\"eu\",\"type\":\"vm\"}"
  grep -q 'dev@ab12cd34ef.agent37.app' "$work/calls" || fail 'git config user not used'
  : >"$work/stub/bodies"
  if create 'environment settings' AGENT37_TEMPLATE=envsnap AGENT37_USER=other AGENT37_CPU=2 \
    AGENT37_MEMORY=4 AGENT37_DISK=6 AGENT37_REGION=us AGENT37_IDLE_TIMEOUT=900; then
    expect 'environment body' "$(cat "$work/stub/bodies")" \
      "{\"template\":\"envsnap\",\"name\":\"$instance_id\",\"auto_sleep\":true,\"idle_timeout_seconds\":900,\"resources\":{\"cpu\":2,\"memory\":4,\"disk\":6},\"region\":\"us\"}"
    grep -q 'other@ab12cd34ef.agent37.app' "$work/calls" || fail 'environment user not used'
    # The sandbox already had a checkout, as a snapshot can: it is kept aside.
    ls -d "$sandbox"/repo.from-template-* >/dev/null 2>&1 || fail 'old checkout not kept'
  fi
fi

# Claude token from the saved file, and the key from the CLI's config.
reset
mkdir -p "$work/home/.config/agent37"
echo "$claude_token" >"$work/home/.config/agent37/claude-token"
printf '{\n  "apiKey": "%s"\n}\n' "$api_key" >"$work/home/.config/agent37/config.json"
if create 'saved credentials' AGENT37_API_KEY=; then
  no_secrets 'saved credentials'
  grep -q "$claude_token" "$sandbox/.claude/settings.json" || fail 'saved token not used'
  expect 'saved key header' "$(cat "$work/stub/headers")" "Authorization: Bearer $api_key"
fi

# The environment wins over the saved token.
reset
mkdir -p "$work/home/.config/agent37"
echo fake-saved-token >"$work/home/.config/agent37/claude-token"
if create 'token precedence' CLAUDE_CODE_OAUTH_TOKEN="$claude_token"; then
  grep -q "$claude_token" "$sandbox/.claude/settings.json" || fail 'environment token not used'
fi

reset
if create 'no token'; then
  grep -q 'not signed in' "$work/err" || fail 'no token: no message'
  [ ! -e "$sandbox/.claude/settings.json" ] || fail 'no token: wrote settings'
fi

reset
if create 'no node in template' CLAUDE_CODE_OAUTH_TOKEN="$claude_token" STUB_REMOTE_PATH="$work/nonode"; then
  grep -q 'template has no node' "$work/err" || fail 'no node: no message'
  [ ! -e "$sandbox/.claude/settings.json" ] || fail 'no node: wrote settings'
fi

# Detached HEAD on a commit that no branch has.
reset
(
  export HOME="$work/home"
  cd "$repo" && git checkout -q --detach && echo two >file && git commit -q -am two
)
if create 'detached HEAD'; then
  expect 'detached commit' "$(git -C "$checkout" rev-parse HEAD)" "$(git -C "$repo" rev-parse HEAD)"
fi

# A new branch at the commit Orca chose, which is not the one checked out.
reset
first=$(git -C "$repo" rev-parse HEAD)
(export HOME="$work/home"; cd "$repo" && echo two >file && git commit -q -am two)
if create 'new branch' ORCA_REPO_BRANCH=topic/new ORCA_REPO_REF_HEAD="$first"; then
  expect 'new branch: name' "$(git -C "$checkout" symbolic-ref --short HEAD)" topic/new
  expect 'new branch: commit' "$(git -C "$checkout" rev-parse HEAD)" "$first"
  expect 'new branch: files' "$(cat "$checkout/file")" one
  expect 'new branch: clean' "$(git -C "$checkout" status --porcelain)" ''
  expect 'new branch: local repository' "$(git -C "$repo" rev-parse -q --verify refs/heads/topic/new || echo none)" none
fi

# A name the user already has: their branch stays, and the sandbox's starts where Orca said.
reset
first=$(git -C "$repo" rev-parse HEAD)
(export HOME="$work/home"; cd "$repo" && git checkout -q other && echo two >file &&
  git commit -q -am two && git checkout -q main)
theirs=$(git -C "$repo" rev-parse refs/heads/other)
if create 'taken branch' ORCA_REPO_BRANCH=other ORCA_REPO_REF_HEAD="$first"; then
  grep -q 'your branch other is at another commit' "$work/err" || fail 'taken branch: no message'
  expect 'taken branch: sandbox' "$(git -C "$checkout" rev-parse HEAD)" "$first"
  expect 'taken branch: local' "$(git -C "$repo" rev-parse refs/heads/other)" "$theirs"
fi

# A start commit that only another remote's branch has.
reset
elsewhere=$(HOME="$work/home" git -C "$repo" commit-tree -p HEAD -m elsewhere 'HEAD^{tree}')
git -C "$repo" update-ref refs/remotes/upstream/main "$elsewhere"
if create 'other remote' ORCA_REPO_BRANCH=from-upstream ORCA_REPO_REF_HEAD="$elsewhere"; then
  expect 'other remote: commit' "$(git -C "$checkout" rev-parse HEAD)" "$elsewhere"
fi

# Failures after the sandbox exists delete it.
reset
refused 'setup fails' 'deleting sandbox ab12cd34ef' STUB_SSH_FAIL='sh -s' CLAUDE_CODE_OAUTH_TOKEN="$claude_token"
grep -q DELETE "$work/stub/methods" || fail 'setup fails: not deleted'
[ ! -e "$state" ] || fail 'setup fails: state file left'
no_secrets 'setup fails'
expect 'setup fails: temporary files' "$(ls "$work/tmp")" ''

reset
refused 'sign-in fails' 'deleting sandbox' STUB_SSH_FAIL='node -e' CLAUDE_CODE_OAUTH_TOKEN="$claude_token"
grep -q DELETE "$work/stub/methods" || fail 'sign-in fails: not deleted'
no_secrets 'sign-in fails'

reset
refused 'SSH never answers' 'could not reach' STUB_SSH_DOWN=1
grep -q DELETE "$work/stub/methods" || fail 'SSH never answers: not deleted'
expect 'SSH attempts are bounded' "$(grep -c '^ssh ' "$work/calls")" 31

# Agent37 refusing the request shows its message and creates nothing.
reset
refused 'rejected setting' 'disk is not a valid shape' STUB_POST_CODE=400 \
  STUB_POST_BODY='{"error":{"code":"invalid_request","message":"disk is not a valid shape"}}'
expect 'rejected setting: calls' "$(cat "$work/stub/methods")" POST
! grep -q 'may exist' "$work/err" || fail 'rejected setting: claims a sandbox may exist'

# A lost response is retried with the same key and body.
reset
if create 'lost response' STUB_LOST=1; then
  expect 'lost response: posts' "$(grep -c POST "$work/stub/methods")" 2
  expect 'lost response: bodies' "$(sort -u "$work/stub/bodies" | grep -c .)" 1
  expect 'lost response: keys' "$(grep -c "Idempotency-Key: $instance_id" "$work/calls")" 2
fi

reset
refused 'all responses lost' "a sandbox named $instance_id may exist" STUB_LOST=9
expect 'all responses lost: posts' "$(grep -c POST "$work/stub/methods")" 4

# destroy

destroy_command=$(step_command destroy) || destroy_command='exit 1'

# A workspace with a recorded sandbox and checkout.
recorded() {
  reset
  mkdir -p "${state%/*}"
  printf 'instanceId=ab12cd34ef\nprojectRoot=/home/node/repo\n' >"$state"
}
# A sandbox whose checkout was never made, so there is nothing to fetch.
unfinished() {
  reset
  mkdir -p "${state%/*}"
  echo 'instanceId=ab12cd34ef' >"$state"
}
deleted_urls() { grep -c 'DELETE .*https://api.agent37.com/v1/instances/ab12cd34ef$' "$work/calls"; }

# $1 labels the case; the rest are environment. The sandbox must be gone after.
destroys() {
  label=$1
  shift
  run "$destroy_command" "$@" || fail "$label: failed: $(cat "$work/err")"
  [ "$(deleted_urls)" -ge 1 ] || fail "$label: did not delete ab12cd34ef"
  [ ! -e "$state" ] || fail "$label: state file left"
  no_secrets "$label"
}

unfinished
destroys 'destroy'
expect 'destroy: one request' "$(cat "$work/stub/methods")" DELETE
expect 'destroy: key header' "$(cat "$work/stub/headers")" "Authorization: Bearer $api_key"
expect 'destroy: temporary files' "$(ls "$work/tmp")" ''

unfinished
destroys 'already deleted' STUB_DELETE_CODE=404
grep -q 'already gone' "$work/err" || fail 'already deleted: no message'

unfinished
mkdir -p "$work/home/.config/agent37"
printf '{\n  "apiKey": "%s"\n}\n' "$api_key" >"$work/home/.config/agent37/config.json"
destroys 'saved key' AGENT37_API_KEY=

unfinished
destroys 'busy then deleted' STUB_BUSY=2
expect 'busy: requests' "$(grep -c DELETE "$work/stub/methods")" 3

# A refusal keeps the record, so a later run can try again.
for code in 401 503; do
  unfinished
  run "$destroy_command" STUB_DELETE_CODE=$code && fail "HTTP $code: succeeded"
  grep -q 'could not delete sandbox ab12cd34ef' "$work/err" || fail "HTTP $code: no message"
  [ -f "$state" ] || fail "HTTP $code: state file removed"
  no_secrets "HTTP $code"
  case $code in 401) tries=1 ;; *) tries=5 ;; esac
  expect "HTTP $code: requests" "$(grep -c DELETE "$work/stub/methods")" $tries
done

# No state file: the id comes from the payload, not Orca's own instanceId.
reset
printf '{"instanceId":"%s","recipeResult":{"userData":{"provider":"agent37","instanceId":"ab12cd34ef"}}}' \
  "$instance_id" >"$work/payload"
stdin_file=$work/payload
destroys 'payload only'
reset
destroys 'payload without environment id' ORCA_VM_INSTANCE_ID=

# No id anywhere: nothing is deleted, and the message says what to look for.
printf '{"instanceId":"%s"}' "$instance_id" >"$work/payload"
reset
run "$destroy_command" && fail 'no id: succeeded'
grep -q "named $instance_id" "$work/err" || fail "no id: unexpected message: $(cat "$work/err")"
no_api_call 'no id'
stdin_file=
reset
run "$destroy_command" ORCA_VM_INSTANCE_ID= && fail 'no id at all: succeeded'
grep -q 'ORCA_VM_INSTANCE_ID' "$work/err" || fail 'no id at all: unexpected message'
no_api_call 'no id at all'

# suspend

suspend_command=$(step_command suspend) || suspend_command='exit 1'
slept_urls() { grep -c 'POST .*https://api.agent37.com/v1/instances/ab12cd34ef/sleep$' "$work/calls"; }

# $1 labels the case, $2 is the number of requests; the rest are environment.
suspends() {
  label=$1 requests=$2
  shift 2
  run "$suspend_command" "$@" || fail "$label: failed: $(cat "$work/err")"
  expect "$label: requests" "$(slept_urls)" "$requests"
  expect "$label: methods" "$(sort -u "$work/stub/methods")" POST
  [ -f "$state" ] || fail "$label: state file removed"
  [ ! -s "$work/out" ] || fail "$label: wrote to stdout"
  expect "$label: temporary files" "$(ls "$work/tmp")" ''
  no_secrets "$label"
}

recorded
suspends 'suspend' 1
expect 'suspend: key header' "$(cat "$work/stub/headers")" "Authorization: Bearer $api_key"

recorded
mkdir -p "$work/home/.config/agent37"
printf '{\n  "apiKey": "%s"\n}\n' "$api_key" >"$work/home/.config/agent37/config.json"
suspends 'suspend with saved key' 1 AGENT37_API_KEY=

recorded
suspends 'suspend after try_again' 3 STUB_BUSY=2

recorded
suspends 'memory not saved' 1 STUB_SLEEP_CODE=502 \
  STUB_SLEEP_BODY='{"error":{"code":"memory_not_saved","message":"a named pipe"}}'
grep -q 'memory was not saved' "$work/err" || fail 'memory not saved: no warning'

# Already asleep without memory: 200 with the reason in the body.
recorded
suspends 'asleep without memory' 1 \
  STUB_SLEEP_BODY='{"id":"ab12cd34ef","status":"sleeping","status_reason":"memory_not_saved"}'
grep -q 'memory was not saved' "$work/err" || fail 'asleep without memory: no warning'

# $1 labels the case, $2 is the expected message, $3 the number of requests.
not_suspended() {
  label=$1 message=$2 requests=$3
  shift 3
  run "$suspend_command" "$@" && fail "$label: succeeded"
  grep -q -- "$message" "$work/err" || fail "$label: unexpected message: $(cat "$work/err")"
  expect "$label: requests" "$(slept_urls)" "$requests"
  no_secrets "$label"
}

recorded
not_suspended 'always busy' 'could not put sandbox ab12cd34ef to sleep' 10 STUB_BUSY=99
recorded
not_suspended 'sleep fails' 'could not put sandbox ab12cd34ef to sleep' 10 STUB_SLEEP_CODE=502 \
  STUB_SLEEP_BODY='{"error":{"code":"sleep_failed","message":"still running"}}'
recorded
not_suspended 'not running' 'could not put sandbox ab12cd34ef to sleep' 1 STUB_SLEEP_CODE=400
recorded
not_suspended 'sandbox gone' 'no longer exists' 1 STUB_SLEEP_CODE=404

reset
printf '{"instanceId":"%s","recipeResult":{"userData":{"instanceId":"ab12cd34ef"}}}' \
  "$instance_id" >"$work/payload"
stdin_file=$work/payload
run "$suspend_command" || fail "suspend from payload: failed: $(cat "$work/err")"
expect 'suspend from payload: requests' "$(slept_urls)" 1
stdin_file=
reset
not_suspended 'suspend with no id' 'cannot tell which sandbox' 0
no_api_call 'suspend with no id'

# resume

resume_command=$(step_command resume) || resume_command='exit 1'
started_urls() { grep -c 'POST .*https://api.agent37.com/v1/instances/ab12cd34ef/start$' "$work/calls"; }
ssh_calls() { grep -c '^ssh ' "$work/calls"; }

# The result is the one create printed, with the same settings.
reset
git -C "$repo" config agent37.user dev
if create 'before resume' CLAUDE_CODE_OAUTH_TOKEN="$claude_token"; then
  cp "$work/out" "$work/created"
  : >"$work/stub/methods"
  : >"$work/stub/headers"
  git -C "$repo" config agent37.user changed
  run "$resume_command" AGENT37_USER=alsochanged || fail "resume: failed: $(cat "$work/err")"
  expect 'resume: result' "$(cat "$work/out")" "$(cat "$work/created")"
  expect 'resume: start requests' "$(started_urls)" 1
  expect 'resume: methods' "$(cat "$work/stub/methods")" POST
  expect 'resume: key header' "$(cat "$work/stub/headers")" "Authorization: Bearer $api_key"
  grep -q '^ssh .*ProxyCommand=.* dev@ab12cd34ef.agent37.app true$' "$work/calls" ||
    fail 'resume: SSH not checked'
  expect 'resume: temporary files' "$(ls "$work/tmp")" ''
  no_secrets resume
fi

# $1 labels the case; the rest are environment. Resume must print a connection.
resumes() {
  label=$1
  shift
  run "$resume_command" "$@" || fail "$label: failed: $(cat "$work/err")"
  grep -q '"host":"ab12cd34ef.agent37.app"' "$work/out" || fail "$label: no connection"
  grep -q '^{"schemaVersion":2,"checkoutMode":"provisioned-root",' "$work/out" ||
    fail "$label: not a provisioned-root result"
  grep -q '"projectRoot":"/home/node/repo"' "$work/out" || fail "$label: no projectRoot"
  no_secrets "$label"
}

# The user comes from the state file, else the payload, else the settings.
recorded
echo 'user=saved' >>"$state"
resumes 'saved user' AGENT37_USER=setting
grep -q '"username":"saved"' "$work/out" || fail 'saved user: not used'
recorded
resumes 'user from setting' AGENT37_USER=setting
grep -q '"username":"setting"' "$work/out" || fail 'user from setting: not used'

recorded
resumes 'still starting' STUB_START_CODE=202 \
  STUB_START_BODY='{"id":"ab12cd34ef","status":"starting"}' STUB_STARTING=2
expect 'still starting: polls' "$(grep -c GET "$work/stub/methods")" 3

recorded
resumes 'resume after try_again' STUB_BUSY=3
expect 'resume after try_again: requests' "$(started_urls)" 4

# $1 labels the case, $2 is the expected message, $3 the number of start
# requests; the rest are environment. Nothing is created or deleted.
not_resumed() {
  label=$1 message=$2 requests=$3
  shift 3
  run "$resume_command" "$@" && fail "$label: succeeded"
  grep -q -- "$message" "$work/err" || fail "$label: unexpected message: $(cat "$work/err")"
  [ ! -s "$work/out" ] || fail "$label: wrote to stdout"
  expect "$label: requests" "$(started_urls)" "$requests"
  ! grep -q DELETE "$work/stub/methods" 2>/dev/null || fail "$label: deleted"
  ! grep -q 'instances -\|instances$' "$work/calls" || fail "$label: created"
  expect "$label: temporary files" "$(ls "$work/tmp")" ''
  no_secrets "$label"
}

recorded
not_resumed 'never running' 'not running after 5 minutes' 1 STUB_START_CODE=202 \
  STUB_START_BODY='{"id":"ab12cd34ef","status":"starting"}' STUB_STARTING=999
expect 'never running: polls are bounded' "$(grep -c GET "$work/stub/methods")" 60
expect 'never running: no SSH' "$(ssh_calls)" 0

recorded
not_resumed 'SSH down' 'could not reach' 1 STUB_SSH_DOWN=1
expect 'SSH down: attempts are bounded' "$(ssh_calls)" 31

recorded
not_resumed 'deleted sandbox' 'no longer exists' 1 STUB_START_CODE=404
expect 'deleted sandbox: no SSH' "$(ssh_calls)" 0
[ -f "$state" ] || fail 'deleted sandbox: state file removed'
recorded
not_resumed 'deleted while starting' 'no longer exists' 1 STUB_GET_CODE=404 STUB_START_CODE=202 \
  STUB_START_BODY='{"id":"ab12cd34ef","status":"starting"}'

recorded
not_resumed 'always busy on start' 'did not start' 24 STUB_BUSY=99
recorded
not_resumed 'start errors' 'did not start' 24 STUB_START_CODE=503
recorded
not_resumed 'memory limit' 'too much memory' 1 STUB_START_CODE=409 \
  STUB_START_BODY='{"error":{"code":"instance_limit_reached","message":"too much memory"}}'
recorded
not_resumed 'unpaid' 'add funds' 1 STUB_START_CODE=402 \
  STUB_START_BODY='{"error":{"code":"insufficient_balance","message":"add funds"}}'

# No state file: the id and checkout come from the payload.
reset
printf '{"instanceId":"%s","recipeResult":{"connection":{"projectRoot":"/home/node/repo"},"userData":{"instanceId":"ab12cd34ef","projectRoot":"/home/node/repo"}}}' \
  "$instance_id" >"$work/payload"
stdin_file=$work/payload
resumes 'resume from payload'
printf '{"recipeResult":{"userData":{"instanceId":"ab12cd34ef","user":"payloaduser","projectRoot":"/home/node/repo"}}}' \
  >"$work/payload"
reset
resumes 'user from payload' AGENT37_USER=setting
grep -q '"username":"payloaduser"' "$work/out" || fail 'user from payload: not used'
stdin_file=
reset
not_resumed 'resume with no id' 'cannot tell which sandbox' 0
no_api_call 'resume with no id'

reset
mkdir -p "${state%/*}"
echo 'instanceId=ab12cd34ef' >"$state"
not_resumed 'no checkout recorded' 'no checkout' 0
no_api_call 'no checkout recorded'

# fetching work back, with suspend and destroy

# Sandbox branches are saved under this name.
prefix=agent37/00000000

# Git in the sandbox checkout, or in the local repository.
in_sandbox() { HOME="$sandbox" git -C "$checkout" "$@"; }
in_repo() { HOME="$work/home" git -C "$repo" "$@"; }
# $1 branch, $2 file content: a new commit in the sandbox or locally.
sandbox_commit() {
  in_sandbox checkout -q "$1" 2>/dev/null || in_sandbox checkout -q -b "$1"
  echo "$2" >"$checkout/file-$2" && in_sandbox add . && in_sandbox commit -q -m "$2"
}
local_commit() {
  in_repo checkout -q "$1"
  echo "$2" >"$repo/file-$2" && in_repo add "file-$2" && in_repo commit -q -m "$2"
}
tip() { git -C "$1" rev-parse -q --verify "refs/heads/$2" || echo none; }
local_refs() { in_repo for-each-ref --format='%(refname) %(objectname)'; }

for step in suspend destroy; do
  case $step in suspend) command=$suspend_command ;; *) command=$destroy_command ;; esac

  reset
  create "$step fetch" || continue
  # Local: main has its own commit and is checked out with unsaved changes;
  # "ahead" has moved past the sandbox's copy.
  in_repo branch checked
  in_sandbox branch -q checked main
  in_repo branch ahead
  in_sandbox branch -q ahead main
  in_repo branch ff
  local_commit ahead local-ahead
  local_commit other local-other
  local_commit main local-main
  in_repo checkout -q main
  echo unsaved >>"$repo/file"
  echo untracked >"$repo/untracked"
  in_repo worktree add -q "$work/tmp-worktree-$step" checked
  sandbox_commit ff sandbox-ff
  sandbox_commit new/branch sandbox-new
  sandbox_commit other sandbox-other
  sandbox_commit checked sandbox-checked
  sandbox_commit main sandbox-main
  local_main=$(tip "$repo" main) local_other=$(tip "$repo" other) local_ahead=$(tip "$repo" ahead)
  local_checked=$(tip "$repo" checked) status=$(in_repo status --porcelain)

  # destroy removes the record, so later runs need it back.
  cp "$state" "$work/record"
  : >"$work/stub/methods"
  run "$command" AGENT37_USER=changed || fail "$step fetch: failed: $(cat "$work/err")"
  expect "$step: new branch" "$(tip "$repo" new/branch)" "$(tip "$checkout" new/branch)"
  expect "$step: fast-forward" "$(tip "$repo" ff)" "$(tip "$checkout" ff)"
  expect "$step: diverged kept" "$(tip "$repo" other)" "$local_other"
  expect "$step: diverged saved" "$(tip "$repo" $prefix/other)" "$(tip "$checkout" other)"
  expect "$step: checked out kept" "$(tip "$repo" main)" "$local_main"
  expect "$step: checked out saved" "$(tip "$repo" $prefix/main)" "$(tip "$checkout" main)"
  expect "$step: worktree branch kept" "$(tip "$repo" checked)" "$local_checked"
  expect "$step: worktree branch saved" "$(tip "$repo" $prefix/checked)" "$(tip "$checkout" checked)"
  expect "$step: local ahead kept" "$(tip "$repo" ahead)" "$local_ahead"
  expect "$step: local ahead not copied" "$(tip "$repo" $prefix/ahead)" none
  expect "$step: local status" "$(in_repo status --porcelain)" "$status"
  expect "$step: local file" "$(cat "$repo/file")" "$(printf 'one\nunsaved')"
  expect "$step: temporary refs" "$(in_repo for-each-ref refs/agent37-incoming)" ''
  [ ! -e "$repo/.git/FETCH_HEAD" ] || fail "$step: wrote FETCH_HEAD"
  grep -q "^ssh .*ProxyCommand=$work/bin/node $work/bin/agent37 tunnel ab12cd34ef.agent37.app .*BatchMode=yes.* node@ab12cd34ef.agent37.app git-upload-pack" "$work/calls" ||
    fail "$step: unexpected fetch: $(grep '^ssh' "$work/calls")"
  no_secrets "$step fetch"

  # Again with nothing new, then after more sandbox commits.
  refs=$(local_refs)
  cp "$work/record" "$state"
  run "$command" || fail "$step again: failed: $(cat "$work/err")"
  expect "$step: unchanged work" "$(local_refs)" "$refs"
  sandbox_commit main sandbox-main-2
  cp "$work/record" "$state"
  run "$command" || fail "$step more: failed: $(cat "$work/err")"
  expect "$step: saved branch fast-forwards" "$(tip "$repo" $prefix/main)" "$(tip "$checkout" main)"
  # Reset in the sandbox to a commit the saved branch already has.
  latest=$(tip "$checkout" main) refs=$(local_refs)
  in_sandbox reset -q --hard HEAD~1
  cp "$work/record" "$state"
  run "$command" || fail "$step reset: failed: $(cat "$work/err")"
  expect "$step: nothing new after a reset" "$(local_refs)" "$refs"
  in_sandbox reset -q --hard "$latest"
  # Rewritten in the sandbox: the earlier saved commit stays.
  first=$(tip "$repo" $prefix/main)
  in_sandbox commit -q --amend -m rewritten
  cp "$work/record" "$state"
  run "$command" || fail "$step rewrite: failed: $(cat "$work/err")"
  expect "$step: saved commit kept" "$(tip "$repo" $prefix/main)" "$first"
  expect "$step: numbered branch" "$(tip "$repo" $prefix/main-2)" "$(tip "$checkout" main)"
  refs=$(local_refs)
  cp "$work/record" "$state"
  run "$command" || fail "$step rewrite again: failed: $(cat "$work/err")"
  expect "$step: numbered branch reused" "$(local_refs)" "$refs"

  in_repo worktree remove --force "$work/tmp-worktree-$step"
done

# Uncommitted changes and commits on a detached HEAD.
# Everything a sandbox worktree $1 holds that a snapshot must not touch.
worktree_state() {
  HOME="$sandbox" git -C "$1" status --porcelain --ignored
  HOME="$sandbox" git -C "$1" ls-files --stage
  HOME="$sandbox" git -C "$1" rev-parse HEAD
  cat "$1"/file* "$1"/new* 2>/dev/null
}
# File $2 as saved on local branch $1.
saved() { in_repo show "$1:$2" 2>/dev/null || echo missing; }
linked=$sandbox/orca/workspaces/repo/my.tree

for step in suspend destroy; do
  case $step in suspend) command=$suspend_command ;; *) command=$destroy_command ;; esac
  reset
  create "$step snapshot" || continue
  cp "$state" "$work/record"

  # The main checkout: staged, unstaged, untracked and ignored files.
  echo '*.ignored' >>"$checkout/.git/info/exclude"
  echo two >"$checkout/file"
  echo staged >"$checkout/new-staged"
  in_sandbox add new-staged
  echo untracked >"$checkout/new-untracked"
  echo secret >"$checkout/new.ignored"
  # A linked worktree with a detached commit, and changes on top of it.
  in_sandbox worktree add -q --detach "$linked" main
  (
    export HOME="$sandbox"
    cd "$linked" && echo detached >file-detached && git add file-detached &&
      git commit -q -m detached && echo more >file
  ) || fail "$step: could not make the linked worktree"
  detached=$(HOME="$sandbox" git -C "$linked" rev-parse HEAD)
  before=$(worktree_state "$checkout"; worktree_state "$linked")

  run "$command" || fail "$step snapshot: failed: $(cat "$work/err")"
  expect "$step: sandbox unchanged" "$(worktree_state "$checkout"; worktree_state "$linked")" "$before"
  main_saved=$prefix/main-uncommitted
  expect "$step: tracked change" "$(saved $main_saved file)" two
  expect "$step: staged file" "$(saved $main_saved new-staged)" staged
  expect "$step: untracked file" "$(saved $main_saved new-untracked)" untracked
  expect "$step: ignored file" "$(saved $main_saved new.ignored)" missing
  expect "$step: snapshot parent" "$(tip "$repo" $main_saved~1)" "$(tip "$checkout" main)"
  expect "$step: local main untouched" "$(in_repo status --porcelain)$(cat "$repo/file")" one
  expect "$step: detached commit" "$(tip "$repo" $prefix/my-tree-detached)" "$detached"
  expect "$step: linked changes" "$(saved $prefix/my-tree-uncommitted file)" more
  expect "$step: linked parent" "$(tip "$repo" $prefix/my-tree-uncommitted~1)" "$detached"
  expect "$step: snapshot temporary refs" "$(in_repo for-each-ref refs/agent37-incoming)" ''
  expect "$step: snapshot temporary files" "$(ls "$work/tmp" | grep -v '^tmp-worktree')" ''

  # Nothing new the second time, even a second later.
  refs=$(local_refs)
  /bin/sleep 1
  cp "$work/record" "$state"
  run "$command" || fail "$step snapshot again: failed: $(cat "$work/err")"
  expect "$step: same snapshot" "$(local_refs)" "$refs"

  # Changed work gets a numbered branch and the earlier one stays.
  first=$(tip "$repo" $main_saved)
  echo three >"$checkout/file"
  cp "$work/record" "$state"
  run "$command" || fail "$step snapshot changed: failed: $(cat "$work/err")"
  expect "$step: earlier snapshot kept" "$(tip "$repo" $main_saved)" "$first"
  expect "$step: newer snapshot" "$(saved $main_saved-2 file)" three

  # A detached HEAD that a local branch already has is not saved again.
  reset
  create "$step detached on a branch" || continue
  in_sandbox checkout -q --detach
  run "$command" || fail "$step detached on a branch: failed: $(cat "$work/err")"
  expect "$step: nothing to save" "$(in_repo for-each-ref refs/heads/agent37)" ''

  # If the snapshot fails, branches still come back.
  reset
  create "$step snapshot fails" || continue
  sandbox_commit new-branch still-fetched
  # suspend carries on; destroy stops, so that nothing is lost.
  if run "$command" STUB_SSH_FAIL='sh -s'; then result=0; else result=1; fi
  case $step in suspend) wanted=0 ;; *) wanted=1 ;; esac
  expect "$step, snapshot fails: exit" "$result" "$wanted"
  expect "$step: branch without snapshot" "$(tip "$repo" new-branch)" "$(tip "$checkout" new-branch)"
  grep -q 'could not save uncommitted' "$work/err" || fail "$step, snapshot fails: no warning"
done

# A failed fetch still sleeps the sandbox, with a warning.
reset
if create 'suspend without fetch'; then
  : >"$work/stub/methods"
  run "$suspend_command" STUB_SSH_DOWN=1 || fail "suspend, SSH down: failed: $(cat "$work/err")"
  grep -q 'could not fetch' "$work/err" || fail 'suspend, SSH down: no warning'
  expect 'suspend, SSH down: slept' "$(slept_urls)" 1
fi

# destroy keeps the sandbox unless its work came back.
# $1 labels the case, $2 is the expected message; the rest are environment.
kept() {
  label=$1 message=$2
  shift 2
  run "$destroy_command" "$@" && fail "$label: succeeded"
  grep -q -- "$message" "$work/err" || fail "$label: unexpected message: $(cat "$work/err")"
  grep -q 'sandbox ab12cd34ef was not deleted' "$work/err" || fail "$label: does not say it was kept"
  grep -q 'git config agent37.discard true' "$work/err" || fail "$label: does not say how to discard"
  expect "$label: delete requests" "$(deleted_urls)" 0
  [ -f "$state" ] || fail "$label: state file removed"
  expect "$label: temporary refs" "$(in_repo for-each-ref refs/agent37-incoming)" ''
  expect "$label: temporary files" "$(ls "$work/tmp")" ''
  no_secrets "$label"
}
# A created workspace with one commit to bring back and no calls recorded yet.
with_work() {
  reset
  create "$1" || return 1
  sandbox_commit new-branch work
  : >"$work/stub/methods"
}
fetched() {
  expect "$1: fetched" "$(tip "$repo" new-branch)" "$(tip "$checkout" new-branch)"
}
methods() { tr '\n' ' ' <"$work/stub/methods"; }

if with_work 'SSH down'; then
  kept 'SSH down' 'could not fetch' STUB_SSH_DOWN=1
  expect 'SSH down: attempts are bounded' "$(ssh_calls)" 32
fi
if with_work 'snapshot fails'; then
  kept 'snapshot fails' 'could not fetch' STUB_SSH_FAIL='sh -s'
  fetched 'snapshot fails'
fi
# A Git that cannot list worktrees must not count as nothing to save.
mkdir "$work/badgit"
cat >"$work/badgit/git" <<STUB
#!/bin/sh
[ "\$1" != worktree ] || exit 1
exec $(command -v git) "\$@"
STUB
chmod +x "$work/badgit/git"
if with_work 'worktrees unlisted'; then
  kept 'worktrees unlisted' 'could not fetch' STUB_REMOTE_PATH="$work/badgit:/usr/bin:/bin"
fi

if with_work 'fetch then delete'; then
  run "$destroy_command" || fail "fetch then delete: failed: $(cat "$work/err")"
  fetched 'fetch then delete'
  expect 'fetch then delete: requests' "$(methods)" 'GET DELETE '
  [ ! -e "$state" ] || fail 'fetch then delete: state file left'
fi

# Discarding deletes without looking at the sandbox.
for how in environment config; do
  if with_work "discard by $how"; then
    if [ "$how" = config ]; then
      git -C "$repo" config agent37.discard true
      run "$destroy_command" STUB_SSH_DOWN=1
    else
      run "$destroy_command" STUB_SSH_DOWN=1 AGENT37_DISCARD=1
    fi || fail "discard by $how: failed: $(cat "$work/err")"
    expect "discard by $how: requests" "$(methods)" 'DELETE '
    expect "discard by $how: no SSH" "$(ssh_calls)" 0
    grep -q 'discarding' "$work/err" || fail "discard by $how: no message"
  fi
done
if with_work 'discard turned off'; then
  git -C "$repo" config agent37.discard true
  kept 'discard turned off' 'could not fetch' STUB_SSH_DOWN=1 AGENT37_DISCARD=false
fi

# No checkout recorded: nothing to fetch.
unfinished
run "$destroy_command" STUB_SSH_DOWN=1 || fail "no checkout: failed: $(cat "$work/err")"
expect 'no checkout: requests' "$(methods)" 'DELETE '
expect 'no checkout: no SSH' "$(ssh_calls)" 0

# A sandbox already deleted elsewhere has nothing to fetch.
recorded
run "$destroy_command" STUB_SSH_DOWN=1 STUB_GET_CODE=404 STUB_DELETE_CODE=404 ||
  fail "gone: failed: $(cat "$work/err")"
expect 'gone: requests' "$(methods)" 'GET DELETE '
expect 'gone: no SSH' "$(ssh_calls)" 0
[ ! -e "$state" ] || fail 'gone: state file left'

# A stopped sandbox is started first.
if with_work 'stopped'; then
  run "$destroy_command" STUB_GET_STATUS=stopped || fail "stopped: failed: $(cat "$work/err")"
  fetched 'stopped'
  expect 'stopped: requests' "$(methods)" 'GET POST DELETE '
  expect 'stopped: start' "$(grep -c 'POST .*/instances/ab12cd34ef/start$' "$work/calls")" 1
fi
if with_work 'cannot start'; then
  kept 'cannot start' 'did not start.*add funds' STUB_GET_STATUS=stopped STUB_START_CODE=402 \
    STUB_START_BODY='{"error":{"code":"insufficient_balance","message":"add funds"}}'
  expect 'cannot start: no SSH' "$(ssh_calls)" 0
fi
if with_work 'never running'; then
  kept 'never running' 'not running after 5 minutes' STUB_STARTING=999
  expect 'never running: polls are bounded' "$(grep -c GET "$work/stub/methods")" 61
  expect 'never running: no start' "$(grep -c POST "$work/stub/methods")" 0
fi

if [ "$failures" -ne 0 ]; then
  echo "$failures failure(s)" >&2
  exit 1
fi
echo "All recipe tests passed."
