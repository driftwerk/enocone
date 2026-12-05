#!/usr/bin/env bash
# Runs a step of the action's script as a Linux runner would, with the stub
# gh, cargo and enocone first on PATH: `action.sh <job folder> <subcommand>`.
# The job folder holds its home, temp folder, outputs, and `calls`, where
# every stub records how it was called. ARCH (default X64) is the runner's
# architecture and ACTION_PATH (default this repository) the action's folder.
set -u
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
job=$1
shift
mkdir -p "$job/home" "$job/temp"
touch "$job/calls"
HOME="$job/home" RUNNER_TEMP="$job/temp" RUNNER_OS=Linux RUNNER_ARCH="${ARCH:-X64}" \
  GITHUB_ACTION_PATH="${ACTION_PATH:-$repo}" GITHUB_OUTPUT="$job/output" GITHUB_PATH="$job/path" \
  STUB_CALLS="$job/calls" PATH="$here/bin:$PATH" \
  bash "$repo/action/enocone-action.sh" "$@"
