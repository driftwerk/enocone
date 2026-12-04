---
area: Navigation
stage: implemented
---

# A click that starts no navigation is followed by what it changed on the page

Used by enocone's own suite.

## When

1. **Someone clicks Note**
   ```browser
   - goto: "{{env.WEB}}/slow-redirect?ms=2000"
   - click: Note
   - expect: { text: Noted }
   ```
