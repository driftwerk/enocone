---
area: Navigation
stage: implemented
---

# Enter pressed in a form whose redirect outlasts the action timeout is followed by a wait for the page it opens

Used by enocone's own suite.

## When

1. **Someone types a reference and presses Enter, and the form redirects two seconds later**
   ```browser
   - goto: "{{env.WEB}}/slow-redirect?ms=2000"
   - fill: { label: Reference, value: R-1 }
   - press: { key: Enter, label: Reference }
   - wait: { url: /slow-redirect/done }
   - expect: { heading: Arrived }
   ```
