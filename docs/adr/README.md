# Architecture decision records

Short documents recording **why**, not what. The specs in `docs/` describe the
current intent; these describe the decision that produced it, including the
options that lost.

Write one when a decision is expensive to reverse, non-obvious, or likely to be
re-litigated by someone reasonable six months from now — including you.

| # | Decision | Status |
| --- | --- | --- |
| [0001](0001-record-architecture-decisions.md) | Record architecture decisions | Accepted |
| [0002](0002-display-link-over-timer.md) | Display link over Timer; drop macOS 13 | Accepted |
| [0003](0003-48x48-sprite-grid.md) | 48×48 sprite grid | Accepted, deferred to Phase 2 |
| [0004](0004-no-care-loop.md) | No care, hunger, or neglect loop | Accepted |
| [0005](0005-permission-free-window-observation.md) | Stay permission-free | Accepted |
| [0006](0006-developer-id-signing.md) | Developer ID over ad-hoc + Homebrew formula | Accepted |
| [0007](0007-library-app-split.md) | Split into PixelPetKit + app shell | Accepted |
| [0008](0008-two-pet-roster.md) | Trim the roster to two pets, and the menu to five items | Accepted |
| [0009](0009-mac-app-store.md) | Ship on the Mac App Store after all | Accepted, deferred to Phase 5 |

## Format

```markdown
# NNNN. Title

**Status:** Proposed | Accepted | Superseded by ADR-XXXX
**Date:** YYYY-MM-DD

## Context
What forced a decision. Facts and constraints, not opinions.

## Decision
What we're doing. Present tense, active.

## Alternatives considered
What lost, and specifically why.

## Consequences
What this costs us, including the bad parts.
```

Never edit an accepted ADR to change its decision. Write a new one and mark the
old **Superseded**. The record of a decision that turned out wrong is more useful
than a tidy file.
