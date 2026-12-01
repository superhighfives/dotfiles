# Plans

Implementation plans move through four directories:

- `backlog/` - rough ideas, unscoped.
- `ready/` - fully specced, ready to pick up.
- `in-progress/` - being implemented. Keep it current as decisions land.
- `done/` - shipped, with `Overview` and `Architecture` sections that record what was built.

Name files `YYYY-MM-DD-kebab-case-name.md`, where the date matches `created`. Names stay stable; only the directory changes.

Every plan starts with frontmatter:

```yaml
---
title: Short title
status: Backlog # Backlog | Ready | In Progress | Complete
created: YYYY-MM-DD
updated: YYYY-MM-DD
---
```

`status` mirrors the directory. Keep `updated` current.
