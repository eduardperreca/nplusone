---
name: False positive
about: nplusone reported an N+1 that isn't one
labels: false positive
---

**The report**

Paste the full warning or error, including the call site and the SQL.

**The code at the call site**

**Why it isn't an N+1**

For example: the loop is bounded and small, the queries hit different
tables, or the repeat is intended.

**Versions**

- nplusone:
- Elixir / OTP:
- Ecto / database adapter:
