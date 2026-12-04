---
area: Navigation
stage: implemented
---

# A click whose redirect outlasts the action timeout is followed by a wait for the page it opens

Used by enocone's own suite.

## When

1. **Someone sends the form, which redirects two seconds later**
   ```browser
   - goto: "{{env.WEB}}/slow-redirect?ms=2000"
   - click: Send
   - wait: { url: /slow-redirect/done }
   - expect: { heading: Arrived }
   ```
