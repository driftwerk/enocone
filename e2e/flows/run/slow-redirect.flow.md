---
area: Running flows
tags: [browser, navigation, timeouts]
owner: enocone
priority: normal
stage: implemented
---

# An action returns once dispatched, so a slow page it opens is waited for under the navigation timeout

A form submit can take a sign-in or a payment through several servers
before the next page loads. If the click waited for that page, the whole
round trip would have to fit in the action timeout, and a slow one would
fail as if the button were missing. The click is judged only on reaching
the button, and the flow's next step waits for the page under the
navigation timeout, which is there for exactly this.

```flowchart
flowchart LR
  1[A form redirects later than the action timeout] --> 2[A click and an Enter send it, and a click starts no navigation]
  2 --> 3[Each action passes once dispatched, and the wait after it passes when the page arrives]
  1 -.->|later than the navigation timeout| 4[The wait fails, naming the URL the browser was still on]
```

## Rules

- `click`, `dblclick`, `check`, `uncheck` and `press` return once the
  browser has dispatched them. The action timeout (`[run] timeout`) bounds
  finding the element and acting on it, never a page the action opens.
- A step that relies on the page an action opens waits for it: `wait: {
  url: … }` (under `[run] navigation_timeout`) or an `expect` on something
  only that page shows. A `goto` straight after a submit can cancel the
  submit's navigation.
- A `wait: { url: … }` that times out names the URL the browser was still
  on.

## Given

1. **The demo app's slow form redirects to its done page once the delay has passed**
   ```http
   # Send the form two seconds late and follow its redirect
   POST: "{{env.WEB}}/slow-redirect?ms=2000"
   expect:
     status: 200
     body: Arrived
   ```

## When

2. **A project whose action timeout is 1s and navigation timeout 5s runs a click and an Enter that each send a form redirecting after 2s, and a click that starts no navigation**
   ```exec
   # Run the slow-redirect project's flows
   run: |
     cp -R "{{env.FIXTURES}}/slow-redirect" "{{run.tmp}}/p"
     "{{env.ENOCONE_BIN}}" --project "{{run.tmp}}/p" run "{{run.tmp}}/p/flows" --out "{{run.tmp}}/out" >/dev/null 2>&1
     echo "exit $?"
   expect: { stdout: "exit 0" }
   ```

## Then

3. **All three flows passed: each action returned before its page arrived, and the wait or expect after it passed**
   ```exec
   # Check the run's summary
   run: cat "{{run.tmp}}/out/results.json"
   expect:
     json:
       "$.summary.passed": 3
       "$.summary.failed": 0
   ```

4. **A form that redirects after 8s fails the wait after 5s, naming the URL the browser was still on**
   ```exec
   # Run the late flow
   run: |
     "{{env.ENOCONE_BIN}}" --project "{{run.tmp}}/p" run "{{run.tmp}}/p/late" --out "{{run.tmp}}/late-out" >/dev/null 2>&1
     echo "exit $?"
   expect:
     stdout: "exit 1"
   ```
   ```exec
   # Check the failed step's error
   run: cat "{{run.tmp}}/late-out/results.json"
   expect:
     json:
       "$.flows[0].attempts[0].steps[0].status": failed
       "$.flows[0].attempts[0].steps[0].error.message": { contains: "URL never matched \"/slow-redirect/done\" (now http://127.0.0.1:4010/slow-redirect?ms=8000)" }
   ```
