#!/usr/bin/env bash
# The GitHub Action's steps. `check`, `install`, `path` and `browsers` install
# enocone; `run` and `publish` run it from the project folder.
#
# Inputs arrive as environment variables (INPUT_*), never pasted into shell
# code. Outputs go to $GITHUB_OUTPUT and the job summary to
# $GITHUB_STEP_SUMMARY.
set -u
out="${GITHUB_OUTPUT:-/dev/null}"
summary="${GITHUB_STEP_SUMMARY:-/dev/null}"
root="${HOME:?}/.cache/enocone-bin"

source_key() {
  local hash
  hash=$(cd "$GITHUB_ACTION_PATH" && find Cargo.toml Cargo.lock crates -type f -not -path '*/target/*' -print0 | sort -z | xargs -0 shasum -a 256 | shasum -a 256 | cut -c1-16)
  echo "enocone-$RUNNER_OS-$RUNNER_ARCH-$hash"
}

stamp() {
  printf '%s\n' "$ENOCONE_KEY" > "$1/source-key"
}

# Whether $root holds an enocone stamped with the key $1.
installed() {
  [ -x "$root/bin/enocone" ] && [ "$(cat "$root/source-key" 2>/dev/null)" = "$1" ]
}

# Moves $root aside and deletes it, so another job sharing this home never
# sees it half removed.
discard() {
  local old
  [ -e "$root" ] || return 0
  old=$(mktemp -d "$root.old.XXXXXX") || return
  mv "$root" "$old/" 2>/dev/null
  rm -rf "$old"
}

# Makes the install in $1 the root. rename(2) refuses a root another job
# created meanwhile instead of moving the install into it (as mv would); a
# concurrent install of the same source is kept, another is replaced.
place() {
  local attempt
  for attempt in 1 2 3; do
    if installed "$ENOCONE_KEY"; then
      rm -rf "$1"
      return 0
    fi
    discard
    perl -e 'rename $ARGV[0], $ARGV[1] or die "$!\n"' "$1" "$root" && return 0
  done
  echo "::error title=enocone::Couldn't put enocone in place at $root after $attempt attempts."
  return 1
}

target_triple() {
  case "$RUNNER_OS/$RUNNER_ARCH" in
    Linux/X64) echo x86_64-unknown-linux-gnu ;;
    Linux/ARM64) echo aarch64-unknown-linux-gnu ;;
    macOS/ARM64) echo aarch64-apple-darwin ;;
    *) return 1 ;;
  esac
}

# "owner/repo ref" of the action itself: from the folder the runner
# downloaded it to (_actions/<owner>/<repo>/<ref>), else from the contexts,
# which can be wrong inside a composite action.
action_source() {
  case "$GITHUB_ACTION_PATH" in
    */_actions/*/*/*)
      local rest=${GITHUB_ACTION_PATH#*/_actions/}
      local owner=${rest%%/*}
      rest=${rest#*/}
      echo "$owner/${rest%%/*} ${rest#*/}"
      ;;
    *)
      if [ -n "${ACTION_REPOSITORY:-}" ] && [ -n "${ACTION_REF:-}" ]; then
        echo "$ACTION_REPOSITORY $ACTION_REF"
      fi
      ;;
  esac
}

# Installs into $1/bin the release archive built from the action's own commit,
# downloading it to $2 with the token $3. Fails when there is no such release;
# a download that doesn't match its checksum stops the action.
install_release() {
  local stage=$1 work=$2 token=$3 repo=${ACTION_REPOSITORY:-} ref=${ACTION_REF:-} version tag target asset status expected
  version=$(sed -n 's/^version = "\(.*\)"/\1/p' "$GITHUB_ACTION_PATH/Cargo.toml" | head -1)
  tag="v$version"
  if ! command -v gh >/dev/null; then
    echo "gh isn't installed, so no release is looked up."
    return 1
  fi
  if ! target=$(target_triple); then
    echo "Releases aren't built for $RUNNER_OS $RUNNER_ARCH."
    return 1
  fi
  if [ -z "$repo" ] || [ -z "$ref" ] || [ -z "$version" ]; then
    echo "The action's repository, ref or version is unknown."
    return 1
  fi
  status=$(GH_TOKEN=$token gh api "repos/$repo/compare/$tag...$ref" --jq .status)
  if [ "$status" != identical ]; then
    echo "$repo@$ref isn't release $tag, or GitHub's API didn't say."
    return 1
  fi
  asset="enocone-$target.tar.gz"
  if ! GH_TOKEN=$token gh release download "$tag" -R "$repo" -p "$asset" -p "$asset.sha256" -D "$work" ||
    [ ! -f "$work/$asset" ] || [ ! -f "$work/$asset.sha256" ]; then
    echo "Release $tag has no $asset with its .sha256."
    return 1
  fi
  read -r expected _ < "$work/$asset.sha256"
  if [ "$(shasum -a 256 "$work/$asset" | cut -d' ' -f1)" != "${expected:-}" ]; then
    echo "::error title=enocone::$asset from release $tag doesn't match its .sha256, so it wasn't installed."
    exit 1
  fi
  if ! { mkdir "$stage/bin" && tar -xzf "$work/$asset" -C "$stage/bin" &&
    [ "$("$stage/bin/enocone" --version 2>/dev/null)" = "enocone $version" ]; }; then
    echo "The enocone in release $tag doesn't run on this runner, or isn't $version."
    rm -rf "${stage:?}/bin"
    return 1
  fi
  echo "Installed enocone from release $tag."
}

case "${1:-}" in
check)
  key=$(source_key)
  read -r repository ref <<< "$(action_source)"
  if installed "$key"; then
    echo "enocone for this source is already installed."
    reuse=true
  else
    discard
    reuse=false
  fi
  {
    echo "key=$key"
    echo "reuse=$reuse"
    echo "repository=$repository"
    echo "ref=$ref"
  } >> "$out"
  ;;
install)
  token=${GH_TOKEN:-}
  unset GH_TOKEN
  if [ "${CACHE_HIT:-}" = true ] && installed "$ENOCONE_KEY"; then
    echo "enocone was restored from the cache."
    exit 0
  fi
  mkdir -p "${root%/*}"
  stage=$(mktemp -d "$root.XXXXXX")
  work=$(mktemp -d)
  trap 'rm -rf "$stage" "$work"' EXIT
  if ! install_release "$stage" "$work" "$token"; then
    echo "Building enocone from the action's source."
    cargo install --locked --path "$GITHUB_ACTION_PATH/crates/enocone-cli" --root "$stage" || exit
  fi
  stamp "$stage"
  place "$stage"
  ;;
path)
  echo "$root/bin" >> "${GITHUB_PATH:-/dev/null}"
  "$root/bin/enocone" --version
  ;;
browsers)
  # Once per job: the runner empties RUNNER_TEMP for each job, and the cache
  # holds the browsers but not the system libraries --with-deps installs.
  installed="${RUNNER_TEMP:?}/enocone-browsers/$ENOCONE_KEY"
  read -ra names <<< "${INPUT_BROWSERS:-}"
  missing=()
  for name in ${names[@]+"${names[@]}"}; do
    [ -e "$installed/$name" ] || missing+=("$name")
  done
  if [ ${#names[@]} -gt 0 ] && [ ${#missing[@]} -eq 0 ]; then
    echo "Already installed in this job: ${names[*]}"
    exit 0
  fi
  enocone install-browsers ${missing[@]+"${missing[@]}"} --with-deps || exit
  mkdir -p "$installed"
  for name in ${missing[@]+"${missing[@]}"}; do
    touch "$installed/$name"
  done
  ;;
run)
  env_args=()
  if [ -n "${INPUT_ENV:-}" ]; then env_args=(--env "$INPUT_ENV"); fi
  # Extra arguments are split on spaces, like a command line (no globbing).
  set -f
  # shellcheck disable=SC2086
  enocone run ${env_args[@]+"${env_args[@]}"} --out enocone-report ${INPUT_ARGS:-} 2>&1 | tee enocone-run.log
  code=${PIPESTATUS[0]}
  set +f
  case $code in
    0) outcome=passed ;;
    1) outcome=failed ;;
    2) outcome=invalid ;;
    *) outcome=error ;;
  esac
  # The run's last line: "3 passed   1 failed   0 flaky   0 pending   0 skipped".
  counts=$(grep -E '^[0-9]+ passed +[0-9]+ failed' enocone-run.log | tail -1)
  passed=$(printf '%s' "$counts" | sed -E 's/^([0-9]+) passed.*/\1/')
  failed=$(printf '%s' "$counts" | sed -E 's/^[0-9]+ passed +([0-9]+) failed.*/\1/')
  rm -f enocone-run.log
  upload=false
  case "${INPUT_UPLOAD:-always}" in
    always) upload=true ;;
    on-failure) [ "$outcome" != passed ] && upload=true ;;
    never) ;;
    *) echo "::warning title=enocone::upload must be always, on-failure or never; uploading anyway." && upload=true ;;
  esac
  {
    echo "exit-code=$code"
    echo "outcome=$outcome"
    echo "passed=${passed:-0}"
    echo "failed=${failed:-0}"
    echo "report=${INPUT_PROJECT:-.}/enocone-report"
    echo "upload=$upload"
  } >> "$out"
  # `enocone run` writes the counts to the job summary itself.
  exit "$code"
  ;;
publish)
  if [ ! -f enocone-report/results.json ]; then
    echo "::notice title=enocone::Nothing to publish: the run didn't produce results.json."
    exit 0
  fi
  if [ -z "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ] && [ -z "${ENOCONE_HUB_TOKEN:-}" ]; then
    echo "::notice title=enocone::Not publishing: this job can't get an OIDC token. Add 'permissions: id-token: write' (pull requests from forks never get one)."
    exit 0
  fi
  if url=$(enocone publish); then
    echo "url=$url" >> "$out"
    echo "::notice title=enocone::Published $url"
    echo "Published to [$url]($url)" >> "$summary"
  else
    echo "::warning title=enocone::Publishing failed; the report is still in the uploaded artifact."
  fi
  ;;
*)
  echo "usage: enocone-action.sh check|install|path|browsers|run|publish" >&2
  exit 64
  ;;
esac
