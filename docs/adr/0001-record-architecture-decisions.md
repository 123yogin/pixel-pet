# 0001. Record architecture decisions

**Status:** Accepted
**Date:** 2026-08-15

## Context

v2 is a craft pass, which means most of its work is *replacing things that
already work with things that work better*. That kind of change attracts the
question "why did you do it that way?" more than feature work does — a 30 fps
timer isn't broken in a way anyone can see, and 32×32 sprites aren't obviously
wrong.

Several v2 decisions are also deliberate refusals: no care loop, no Accessibility
permission, no Mac App Store, the pet never speaks. Refusals decay faster than
anything else in a codebase, because the reasoning lives in one person's head and
adding the missing thing always looks like an improvement.

## Decision

Record decisions that are expensive to reverse, non-obvious, or likely to be
re-litigated as numbered ADRs in `docs/adr/`.

Non-goals in [V2-PLAN.md](../V2-PLAN.md#3-non-goals) each point at an ADR.
Removing one from that table requires writing a superseding ADR that argues
against the original.

## Alternatives considered

**Commit messages.** They scroll away, they aren't indexed, and nobody reads a
2024 commit before making a 2026 change.

**Comments in the code.** Good for local *what*, useless for *why we rejected the
alternative* — the alternative isn't in the file.

**A single DECISIONS.md.** Becomes a wall of text where old and current decisions
are indistinguishable. Numbered files make supersession legible.

## Consequences

- A little ceremony on decisions that turn out not to matter.
- The docs and the ADRs can drift apart. Mitigated by the rule that specs state
  *intent* and ADRs state *why* — they overlap as little as possible.
- Someone proposing a rejected idea can be pointed at a document instead of an
  argument. That's the whole point.
