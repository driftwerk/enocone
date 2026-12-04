---
area: Navigation
stage: implemented
---

# A redirect that outlasts the navigation timeout fails the wait for the page it opens

Used by enocone's own suite.

## When

1. **Someone sends the form, which redirects eight seconds later**
   ```browser
   - goto: "{{env.WEB}}/slow-redirect?ms=8000"
   - click: Send
   - wait: { url: /slow-redirect/done }
   ```
