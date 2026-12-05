---
area: CI
tags: [github-action, ci, install]
owner: enocone
priority: normal
stage: implemented
---

# The GitHub Action installs enocone once per job, from a release when its commit is one

A job often uses the action several times. Each use restored the cache
(the binary and the browsers, hundreds of MB) and built enocone whenever the
restore missed, even when an earlier use in the same job had installed it.
A rate-limited restore then cost a full build. After its pin moved to a new
commit, the first run built enocone from source, although a release built
from that commit could serve it.

```flowchart
flowchart LR
  1[Stub gh and cargo, and release assets] --> 2[The action installs enocone]
  2 -->|commit is a release| 3[Release archive, checked against its .sha256]
  2 -->|no release, or gh can't say| 4[cargo install]
  3 --> 5[Stamped with the source's key]
  4 --> 5
  5 --> 6[A later use in the job reuses it, and its browsers]
  3 -.->|checksum mismatch| 7[The action fails]
```

## Rules

- The source's key is `enocone-<os>-<arch>-<hash of the action's source>`;
  it is also the cache key. Every install writes it to
  `~/.cache/enocone-bin/source-key`.
- A use that finds an installed enocone stamped with its key neither
  restores the cache nor installs.
- Otherwise a cache hit that restored the binary is stamped and used.
- Otherwise, when the action's commit is the release `v<version in
  Cargo.toml>` and that release has the runner's archive and its `.sha256`,
  the archive is installed, if it matches the checksum and its enocone runs.
  The repository and ref come from the folder the runner downloaded the
  action to (`_actions/<owner>/<repo>/<ref>`), else from the
  `github.action_*` contexts, read before the action's own steps use other
  actions.
- An archive that doesn't match its `.sha256` fails the action. Anything else
  that keeps a release from being used (no `gh`, an API error, another
  commit, a missing asset or checksum, a runner with no build, an enocone
  that doesn't run) builds enocone with `cargo install`.
- An install replaces `~/.cache/enocone-bin` as a whole, so a build never
  sits beside an older release's Playwright driver.
- Each browser is installed, with its system libraries, once per job.

## Given

1. **A runner with nothing installed works out the source's key and installs nothing yet**
   ```exec
   # Run the check step in an empty job
   run: |
     "{{env.FIXTURES}}/action-install/action.sh" "{{run.tmp}}/fresh" check
     cat "{{run.tmp}}/fresh/output"
   expect: { stdout: { matches: "^key=enocone-Linux-X64-[0-9a-f]{16}\\nreuse=false\\nrepository=\\nref=\\n$" } }
   capture: { key: { regex: "key=(\\S+)" } }
   ```

2. **Release assets: one good, one tampered, one unsigned, one whose enocone fails, and none**
   ```exec
   # Write the release folders the stub gh serves
   run: |
     "{{env.FIXTURES}}/action-install/releases.sh" "{{run.tmp}}/release"
     ls "{{run.tmp}}/release"
   expect: { stdout: "broken\ngood\nnone\ntampered\nunsigned\n" }
   ```

## When

3. **The action installs enocone in each job, from the release only when its commit is that release and the archive is sound**

   | job          | arch | compare     | release  | installed?                                                 |
   |--------------|------|-------------|----------|------------------------------------------------------------|
   | tagged       | X64  | identical   | good     | exit 0, stamped, enocone released, driver, cargo 0, errors 0 |
   | other-commit | X64  | ahead       | good     | exit 0, stamped, enocone built, no driver, cargo 1, errors 0 |
   | api-down     | X64  | unavailable | good     | exit 0, stamped, enocone built, no driver, cargo 1, errors 0 |
   | no-asset     | X64  | identical   | none     | exit 0, stamped, enocone built, no driver, cargo 1, errors 0 |
   | unsigned     | X64  | identical   | unsigned | exit 0, stamped, enocone built, no driver, cargo 1, errors 0 |
   | broken       | X64  | identical   | broken   | exit 0, stamped, enocone built, no driver, cargo 1, errors 0 |
   | other-arch   | X86  | identical   | good     | exit 0, stamped, enocone built, no driver, cargo 1, errors 0 |
   | tampered     | X64  | identical   | tampered | exit 1, unstamped, not installed, no driver, cargo 0, errors 1 |

   ```exec
   # Install in the row's job, then read what it left
   run: |
     job="{{run.tmp}}/{{row.job}}"
     mkdir -p "$job"
     ARCH="{{row.arch}}" STUB_STATUS="{{row.compare}}" STUB_RELEASE="{{run.tmp}}/release/{{row.release}}" \
       ACTION_REPOSITORY=acme/tool ACTION_REF=0123abc ENOCONE_KEY="{{key}}" \
       "{{env.FIXTURES}}/action-install/action.sh" "$job" install > "$job/log" 2>&1
     code=$?
     bin="$job/home/.cache/enocone-bin"
     [ "$(cat "$bin/source-key" 2>/dev/null)" = "{{key}}" ] && stamp=stamped || stamp=unstamped
     version=$("$bin/bin/enocone" --version 2>/dev/null) || version="not installed"
     [ -f "$bin/bin/playwright-driver/package/cli.js" ] && driver=driver || driver="no driver"
     echo "exit $code, $stamp, $version, $driver, cargo $(grep -c '^cargo' "$job/calls"), errors $(grep -c '^::error' "$job/log")"
   expect: { stdout: "{{row.installed}}" }
   ```

## Then

4. **A later use in the job reuses enocone stamped with its key, and not one stamped with another key or missing its binary; a reuse skips the cache and the install**
   ```exec
   # Check the tagged job, then the same job with another stamp, then without its binary, and count the steps a reuse skips
   run: |
     action="{{env.FIXTURES}}/action-install/action.sh"
     job="{{run.tmp}}/tagged"
     bin="$job/home/.cache/enocone-bin"
     "$action" "$job" check >/dev/null && grep reuse= "$job/output" | tail -1
     echo other > "$bin/source-key" && "$action" "$job" check >/dev/null && grep reuse= "$job/output" | tail -1
     echo "{{key}}" > "$bin/source-key" && rm "$bin/bin/enocone" && "$action" "$job" check >/dev/null && grep reuse= "$job/output" | tail -1
     f=action.yml; [ -f "$f" ] || f=../action.yml
     grep -c "if: steps.src.outputs.reuse != 'true'" "$f"
   expect: { stdout: "reuse=true\nreuse=false\nreuse=false\n2\n" }
   ```

5. **A cache hit that restored the binary is stamped and used as it is; one that didn't installs enocone**
   ```exec
   # Install after a cache hit in a job whose home holds an unstamped enocone, and in an empty one
   run: |
     action="{{env.FIXTURES}}/action-install/action.sh"
     mkdir -p "{{run.tmp}}/hit/home/.cache/enocone-bin/bin"
     cp "{{env.FIXTURES}}/action-install/bin/enocone" "{{run.tmp}}/hit/home/.cache/enocone-bin/bin/"
     for job in hit miss; do
       CACHE_HIT=true STUB_STATUS=ahead ACTION_REPOSITORY=acme/tool ACTION_REF=0123abc ENOCONE_KEY="{{key}}" \
         "$action" "{{run.tmp}}/$job" install >/dev/null 2>&1
       echo "$job: $(cat "{{run.tmp}}/$job/home/.cache/enocone-bin/source-key"), cargo $(grep -c '^cargo' "{{run.tmp}}/$job/calls" 2>/dev/null)"
     done
   expect: { stdout: "hit: {{key}}, cargo 0\nmiss: {{key}}, cargo 1\n" }
   ```

6. **The repository and ref come from the folder the runner downloaded the action to, else from the contexts, and the release is looked up with them**
   ```exec
   # Check from a folder laid out as the runner downloads actions, then from this repository with and without contexts, then install from the first
   run: |
     action="{{env.FIXTURES}}/action-install/action.sh"
     repo=$(cd "{{env.FIXTURES}}/../.." && pwd)
     mkdir -p "{{run.tmp}}/runner/_actions/acme/tool"
     ln -s "$repo" "{{run.tmp}}/runner/_actions/acme/tool/v1"
     ACTION_PATH="{{run.tmp}}/runner/_actions/acme/tool/v1" ACTION_REPOSITORY=actions/cache ACTION_REF=v6 "$action" "{{run.tmp}}/folder" check
     ACTION_REPOSITORY=acme/tool ACTION_REF=0123abc "$action" "{{run.tmp}}/contexts" check
     ACTION_REF=0123abc "$action" "{{run.tmp}}/local" check
     for job in folder contexts local; do grep -E '^(repository|ref)=' "{{run.tmp}}/$job/output" | paste -sd ' ' -; done
     ACTION_PATH="{{run.tmp}}/runner/_actions/acme/tool/v1" ACTION_REPOSITORY=acme/tool ACTION_REF=v1 STUB_STATUS=identical \
       STUB_RELEASE="{{run.tmp}}/release/good" ENOCONE_KEY="{{key}}" "$action" "{{run.tmp}}/folder" install >/dev/null 2>&1
     version=$(sed -n 's/^version = "\(.*\)"/\1/p' "$repo/Cargo.toml" | head -1)
     sed "s/v$version/v<version>/g" "{{run.tmp}}/folder/calls"
   expect:
     stdout: "repository=acme/tool ref=v1\nrepository=acme/tool ref=0123abc\nrepository= ref=\ngh api repos/acme/tool/compare/v<version>...v1 --jq .status\ngh release download v<version> -R acme/tool -p enocone-x86_64-unknown-linux-gnu.tar.gz -p enocone-x86_64-unknown-linux-gnu.tar.gz.sha256 -D "
   ```

7. **The PATH step puts the installed enocone first and prints its version**
   ```exec
   # Run the PATH step in the job that installed the release
   run: |
     "{{env.FIXTURES}}/action-install/action.sh" "{{run.tmp}}/folder" path
     cat "{{run.tmp}}/folder/path"
   expect: { stdout: { matches: "^enocone released\\n.*/folder/home/\\.cache/enocone-bin/bin\\n$" } }
   ```

8. **Each browser is installed once per job, and a browser asked for later is installed on its own**
   ```exec
   # Ask for chromium twice, then chromium and firefox, then the default list, and list the installs
   run: |
     action="{{env.FIXTURES}}/action-install/action.sh"
     for browsers in chromium chromium "chromium firefox" ""; do
       INPUT_BROWSERS="$browsers" ENOCONE_KEY="{{key}}" "$action" "{{run.tmp}}/browsers" browsers >/dev/null
     done
     cat "{{run.tmp}}/browsers/calls"
   expect: { stdout: "enocone install-browsers chromium --with-deps\nenocone install-browsers firefox --with-deps\nenocone install-browsers --with-deps\n" }
   ```
