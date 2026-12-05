# enocone

Business flows written as Markdown documents that people can read, review and
discuss — and that also run as end-to-end tests (HTTP + browser). The report is
the same documents, with what happened added to each step.

An AI agent writes and maintains the flows through the enocone MCP server. That
works for features that don't exist yet: the agent drafts the flows, people
review them, and the agent builds the feature until they pass. It also works
for systems that already exist: the agent explores the app and backfills the
flows.

```markdown
# Client accepts and pays a conveyancing quote from the emailed link

## When

3. **Jane opens the acceptance link from her email and accepts the terms**
   ```browser
   - goto: /public/quotes/{{quote_id}}/accept/{{accept_token}}
   - check: { label: I accept the terms of engagement }
   - click: Accept quote
   ```
```

See [`docs/architecture.md`](docs/architecture.md) for the design and
[`crates/enocone-mcp/src/guide.md`](crates/enocone-mcp/src/guide.md) for the full format.

## Quick start

```bash
brew install driftwerk/tap/enocone  # macOS (Apple Silicon) and Linux; or: cargo install --path crates/enocone-cli
enocone install-browsers            # Chromium for browser steps
enocone doctor                      # checks the installation

enocone init                        # enocone.toml, an example flow, .mcp.json
enocone init --name shop --hub https://enoc.one   # also [hub] and a CI workflow that publishes there
enocone validate
enocone run --env local --open      # run and open the report
enocone docs --open                 # the documents only, nothing runs
enocone list                        # stage and implementation status per flow
enocone list --stage draft          # what's waiting for review
enocone approve quotes.accept       # stage: approved, approved_by: your git name and today's date
enocone stage quotes.accept review  # move a flow to any stage
enocone run --prototype             # browser steps against the mockups, before the feature exists
enocone prototype --open            # click through the mockups
enocone render-screen quote         # draw screens/quote.html with the theme, as a PNG
```

Try the demo against the bundled fixture app:

```bash
cargo run -p enocone-fixture &      # http://127.0.0.1:4010
enocone --project examples/demo run --open
```

## Lifecycle

| stage | meaning | run? |
|---|---|---|
| `draft` / `review` | proposed behaviour, being discussed | no — shown as Pending |
| `approved` | agreed; blocks are being added | steps that have blocks run; the rest are Pending |
| `implemented` (default) | every step has blocks | yes |

`--fail-on-pending` makes pending steps fail the run.

Approving is a person's change in git: `enocone approve` edits only the
frontmatter and prints the `git commit` to record it. The MCP server can't
approve; it asks you to.

## Designs in the document

Flows can carry the pictures people need to agree on behaviour. They live in
the same Markdown, and the report shows them with the results:

- **Flow charts.** A `flowchart` block in a Mermaid-style syntax. Boxes
  numbered by step turn green, red or grey with that step's result.
- **Mockup screens.** A `screen` block refers to `screens/<name>.html`. These
  are mockups written in the product's own style using the project's
  `theme/` (`theme.css`, or `tokens.json` in the W3C design-token format that
  Figma variables export to). After a run, each mockup sits next to a
  screenshot of what was built.
- **Storyboards.** A `storyboard` block lists how screens lead to each other.
  The report draws them as thumbnails with arrows labelled by step.
- **Prototype runs.** `enocone run --prototype` serves the screens at their
  paths and runs the browser steps against them. http, exec and email steps
  are skipped, and `sample:` values stand in for what they would have
  captured. The same steps later run against the real app.

````markdown
```flowchart
flowchart LR
  1[Quote sent] --> 2[Client accepts] --> 3[Pays by card]
  2 -.->|declines| chase[Reminder]
```
````

## Email and commands

- **`email` blocks** wait for a message in a sandbox mailbox, check it and
  capture its links. Set the mailbox under `[email]`: a Postmark sandbox
  server, Mailpit or MailHog. Only messages sent after the flow started
  count.
- **`exec` blocks** run a command and check its exit code, output or JSON.
  This is useful for CLIs and for seeding data. They are off unless
  `[run] allow_exec = true`. Start each with a `# title` saying what it does:
  the report shows reviewers that line, with the command folded underneath.

```toml
[email]
provider = "postmark"                       # or mailpit / mailhog
token = "{{secret.POSTMARK_SANDBOX_TOKEN}}"

[auth.staff]
type = "browser"
login = "auth/sign-in"
token = { url = "{{env.WEB}}/api/auth/session", path = "$.accessToken", refresh = "60s" }
```

`refresh` re-reads a short-lived access token from the saved browser session
when it gets that old, so long suites keep working. A refresh opens the token
URL in a browser and then fetches it from that page, so the URL is requested
twice per refresh: keep that in mind if it has side effects or a rate limit.
A refresh gives up after the step timeout (`[run] timeout`), and a sign-in
(the whole login fragment) after six step timeouts; a sign-in that a login
runs for another profile counts against that login's six too. Every use
waiting on one gets its outcome and none of them starts another, unless the
attempt is cancelled, when one of them starts it again.

Uses that need only the saved sign-in (browser blocks with `as:`, http
blocks with `session: browser` and `auth:`, and browser sessions opened
through the MCP server to explore) take the last good sign-in at once: they
never wait for a refresh in progress and never refresh the token themselves.
Only before the profile's first sign-in do they wait, for that sign-in.
A sign-in that fails answers every use of the profile for the rest of the run.

A refresh that fails keeps the saved sign-in. For the next 30 seconds, the
uses of that profile that need its token fail with the refresh's error:
http blocks with `auth:`, including ones tried through the MCP server. The
uses that need only the saved sign-in keep working. After the 30 seconds,
the next use that needs the token tries again.

A login fragment ends with a step only the signed-in page satisfies, such as
an `expect` on its Sign out button: enocone saves the browser's cookies as
soon as the fragment's last step passes, and the click that submits the
login does not wait for the answer.

A login fragment must not sign in as its own profile, directly or through
other profiles' logins (for example `as: staff` or `auth: staff` inside
staff's own login): enocone refuses such a sign-in instead of waiting forever.
Profile names filled in from templates are checked as each one is used: a
login that would sign in as a profile whose login is under way and waiting,
directly or through other logins, on it fails at once with an error naming
the chain of profiles, also when two flows start the loop from opposite ends.

## Routed requests

Pages often load services a suite must not call: ones that charge per call,
send real messages or have no test environment. `[[run.routes]]` answers
those requests in every browser session, so they never leave the browser:

```toml
[[run.routes]]
url = "https://maps.example.com/api/js*"     # a Playwright URL glob
fulfil = { file = "stubs/maps.js", content_type = "text/javascript" }

[[run.routes]]
url = "https://maps.example.com/**"
abort = true
```

`fulfil` answers with a file relative to the project root, read when the
project loads, with an optional `status` (default 200) and `content_type`.
`abort = true` fails the request as a content blocker would. The first route
that matches answers; anything else goes to the network. Route URLs are
Playwright globs, unlike a `requests:` check's: `*` stops at `/` and `**`
crosses it, so a check's `*/api/…` is `**/api/…` in a route, and a route
that matches nothing lets the request through. `http` blocks are
not routed. A route with no answer or two, an empty `url`, unbalanced or nested `{}`, a
bad status or a missing file stops the project from loading.

## Tables of examples

A rule with many cases can be one step with a Markdown table. The step's
blocks run once per row, with that row's values as `{{row.<column>}}`, and
each row passes or fails on its own. A header ending in `?` is an expected
result:

````markdown
1. **The discount depends on the customer and the order total**

   | customer  | total | discount? |
   |-----------|------:|----------:|
   | new       |    40 |        0% |
   | returning |   120 |       10% |

   ```http
   POST: "{{env.API}}/discount"
   json: { customer: "{{row.customer}}", total: "{{row.total}}" }
   expect: { json: { $.discount: "{{row.discount}}" } }
   ```
````

The report shows the table with each row's result, and reviewers on the team
site can comment on a single row. For data with parts, a second table links
to the first: name them with `Table: orders` and `Table: items` lines, give
`items` an `orders` column, and `{{row.items}}` is that order's items.
Tables that don't link to each other are separate lists of cases: the step
runs for every row of each. Expected values can come from the row as well (`status: "{{row.status}}"`),
so one table can state who gets 200, 403 or 404.

A step, or each row of its table, can run only if a condition holds:
`Only if: {{row.status}} == "Pending"`. When it doesn't, it's skipped, and the
report shows the values it saw.

A step can also repeat over a list captured earlier: a line
`For each: {{old_ids}}` runs its blocks once per item, as `{{item}}`, so a
setup flow can delete every old resource before creating a fresh one.

An `http` block with `session: browser` sends the signed-in browser's
cookies, for endpoints that accept only a browser session.

A browser action (`click`, `press`, `check`…) returns once the browser has
dispatched it: the action timeout (`[run] timeout`) covers finding the
element and acting on it, not the page the action opens. A step that relies
on that page waits for it first: `wait: { url: … }` waits up to
`[run] navigation_timeout`, so a slow sign-in or payment redirect is judged
by the navigation timeout, and an `expect` on something only that page shows
waits up to the action timeout. A `goto` straight after a submit can cancel
the submit's navigation.

A browser step can check the requests the page made with a `requests:`
action: how many matched a URL pattern, their status, and where they went
(`"*/api/admin/*"` with `count: 0` checks a screen never calls the admin
API). Only method, URL and status are recorded.

Captures that grant access, such as an invite link from an email, can be
marked `secret: true` (or listed under `[mask] captures` in enocone.toml).
They are then masked as `•••name•••` in results, reports and published runs.

## The team site

`enocone serve` (or enoc.one) shares flows, runs and review comments with the
team. Projects are private to their members. An owner can make an
open-source project public on its Members page: anyone with the link can
then read its flows, runs and comments (reviewers' email addresses are never
shown), and only members can comment or publish.

Runs are kept for 30 days. An owner can delete a run at once from its page
(for example, one that recorded something it shouldn't), or through
`DELETE /api/projects/<slug>/runs/<id>`, which also accepts the CI workflow
that published the run. The Publishing page records who deleted what.

## With an AI agent

`enocone init` writes a `.mcp.json` that runs `enocone mcp` (stdio). The server provides:

- **Tools.** Explore with `browser_open`, `browser_act`, `http_request` and `describe_api`. Write with `validate_flow`, `dry_run_flow` and `write_flow`. Run and investigate with `run_flows` and `get_failures`.
- **Prompts.** One per stage of the lifecycle: `design_feature_flows`, `backfill_flows`, `implement_flow` and `triage_failures`.
- **The team site.** With `[hub]` in `enocone.toml`: `hub_status`, `publish_run` (so people can review a draft) and `review_comments` (what they said about it). The AI uses your `enocone login`; it never handles a password.

To use enocone in every project with Claude Code, not just where `.mcp.json` is:
`claude mcp add enocone --scope user -- enocone mcp`.

## Secrets

Write `{{secret.NAME}}` in flows or in `enocone.toml`. The value comes from the environment, or from
`.enocone.env` next to `enocone.toml` (git-ignored). It is masked in reports and in MCP
responses. Override any env variable in CI with `ENOCONE_VAR_<NAME>`.

## CI

```yaml
- uses: driftwerk/enocone@v0
  with:
    project: e2e
    env: staging
    args: --tag smoke --retries 1
  env:
    APP_USER: ${{ secrets.APP_USER }}
    APP_PASSWORD: ${{ secrets.APP_PASSWORD }}
```

The run writes `enocone-report/`: `index.html` (add `--single-file` to embed screenshots),
`results.json`, `junit.xml` and `summary.md`. It also appends to the GitHub step summary.
Exit codes: `0` passed, `1` failures, `2` flow document errors, `3` could not run.

The action's outputs are `outcome` (`passed`, `failed`, `invalid` or `error`),
the `passed` and `failed` flow counts, `report-url` when the run was
published, `exit-code` and `report`. `upload: on-failure` (or `never`)
uploads the report only when something failed, and `retention-days` sets how
long GitHub keeps it.

The action installs enocone and the browsers once per job; later uses in the
same job reuse them. The first use restores them from the Actions cache,
keyed by the action's source. On a cache miss, when the action's commit is a
release (pinned to `vX.Y.Z`, to a commit tagged with it, or to `v0`), it
installs that release's archive for Linux (x64, arm64) or macOS (Apple
Silicon) after checking it against its `.sha256` and that its enocone
reports the release's version. An archive that doesn't match its `.sha256`
fails the action. Otherwise, it builds enocone with `cargo install`,
which needs a Rust toolchain. It looks up the release with `gh` and the job's
`github.token`, and builds when either is unavailable.

A `Dockerfile` builds an image with Chromium for container-based CI.

## enocone tests itself

[`e2e/`](e2e) is an enocone project that specifies enocone. Each feature
started as a draft flow there, was reviewed and approved, and was then built
until the flow passed. Its fixtures are small projects that the flows run
the `enocone` binary against.

```bash
cargo build -p enocone-cli
cargo run -p enocone-fixture &      # the demo app on :4010
enocone --project e2e run --open
```

## Workspace

| crate | |
|---|---|
| `enocone-spec` | flow document parser, block model, templates, results schema |
| `enocone-engine` | runner, HTTP steps, browser steps, auth profiles, secret masking, `Driver` trait |
| `enocone-driver-playwright` | the default browser driver (playwright-rs) |
| `enocone-report` | the HTML report/docs page, JUnit, Markdown summary |
| `enocone-mcp` | MCP server and shared run orchestration |
| `enocone-cli` | the `enocone` binary |
| `enocone-fixture` | a small conveyancing app the tests run against |
