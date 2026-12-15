# Truths

> Status: R2 pilot, draft. Nothing here is accepted yet. Until a truth is
> accepted, `docs/requirements.md` and the other docs stay in charge.

This folder holds the logger's **requirements** in R2 form: one file per truth,
each with an ID, version, status, owner, rationale, an example table and
Always/Never lines. See the R2 philosophy (jasonshelley/rsquared,
`docs/philosophy.md`) for the form.

Truths are moved here one slice at a time. When a slice is accepted, the parts
of the old docs it replaces are cut down to a pointer here.

| Slice | Folder | State |
|---|---|---|
| Movement rule: distance moved and time on the water | [move/](move/) | Draft |
| Data safety: streams, never deleting, row checks | | Next |
| Bluetooth sync protocol (contract between logger and app) | | Later |

## Reading a truth

- The front matter is for tools: `id`, `version`, `status` (draft, accepted,
  retired), `owner`, `units` that implement it, how it's `verified`, and links.
- The **statement** is one plain sentence.
- Each **example** row becomes one test case.
- Each **Always** / **Never** line is a condition about one instance. Read it
  as "It should always (or never) be the case that ...". They become property
  tests.
- **Accepted limits** are imperfections the owner has agreed to live with, so
  they aren't reported as defects.

## Traceability

[TRACE.md](TRACE.md) maps each example row and Always/Never line to the tests
that verify it, and lists the gaps.
