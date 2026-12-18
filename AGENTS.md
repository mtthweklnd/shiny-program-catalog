## User-Facing Copy & Non-Technical Docs

Write all UI text, tooltips, error messages, and stakeholder-facing docs for actuaries and non-technical teammates. Describe what happens to the business record (history, effective dates, runs), never how the app stores or renders it.

- **Plain everyday phrasing:** Use direct verbs and common prepositions (_using_, _with_, _from_ instead of _via_). Skip prompt filler (_targeted_, _operational_, _leverage_, _granular_, _seamless_). If deleting an adjective leaves the meaning intact, cut it.
- **Keep code names out of the UI:** Never expose database, sync, or React/design-system terms in labels or helper text. Keep internal identifiers unchanged in code; translate them only in visible copy.
- **State business effects, not mechanics:** Instead of explaining keys or delete flags, explain whether users can edit a record and whether past runs keep it.
- **Spell-check labels:** Verify spelling on all visible copy and docs before finishing a slice.

### Word Replacements

| Avoid in UI / docs | Use instead |
| --- | --- |
| propagate (or _propogate_) | apply to, copy to, update across |
| via | using, with, from (or drop it) |
| controlled | managed by [team], locked, restricted to |
| picker | dropdown, menu, or "Choose a [field]" |
| tone (for color) | color, label color, shade |
| immutable | locked, cannot be edited, fixed after creation |
| auto-assigned sequential integer | ID assigned automatically (or omit) |
| soft-deactivated / soft-deleted | inactive (hidden from new runs, kept for history) |
| targeted / operational (as padding) | delete, or name the exact item |
