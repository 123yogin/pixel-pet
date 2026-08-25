# 0004. No care, hunger, or neglect loop

**Status:** Accepted
**Date:** 2026-08-15

## Context

The obvious next feature for a desktop pet is a care loop: the pet gets hungry,
you feed it, it's happy. This is the Tamagotchi mechanic, and it is genuinely
powerful — the "Tamagotchi effect" is a documented attachment phenomenon, and the
loop of *creature has a need → you fill it → you feel warmth* is close to the
mechanism that bonds caretakers to infants.

Duolingo built an enormous parasocial brand on exactly this. Duo gets sad when
you don't practice and appears hurt when people delete the app, and it works.

It works *there* for a specific reason: the user chose an app whose entire purpose
is to nag them toward a goal they set. The nagging is the service.

Pixel Pet has no goal. It lives over someone's actual job.

## Decision

**No hunger, no decay, no needs, no neglect state, no notifications about the
pet. The pet never dies and is never disappointed in you.**

The pet is happy unconditionally.

The existing `eating` state stays as a *user-triggered action* — "Crunch Some
Kibble" is something you can ask the pet to do because it's charming to watch,
not something it needs.

## Alternatives considered

**A full care loop with notifications.** Rejected. It is guilt-powered, and guilt
over a decorative overlay converts every "I love this" into an eventual
uninstall. It also breaks rule 8 of the annoyance list — the pet never sends a
push — and pushes hard against rule 1, never interrupt.

**A gentle care loop with no penalty** — the pet gets "hungry" but nothing bad
happens. Rejected as the worst of both: it still introduces an unattended state
the user feels responsible for, while providing none of the mechanic's actual
force. A need with no consequence is just a notification you learn to ignore.

**Stats and streaks without needs** — hours together, favorite perch, longest
nap. Genuinely tempting and *not* rejected in principle, but out of scope for v2
and it needs care: a streak is a decay mechanic wearing a different hat the
moment it can break.

## Consequences

- We give up the strongest known retention mechanic in this genre. Accepted
  knowingly.
- Engagement is driven instead by aliveness cues and rare behaviors
  ([BEHAVIOR.md](../BEHAVIOR.md)) — the pet is worth watching, not worth tending.
- This aligns the product with the capybara, which is both its best animal and
  its correct emotional thesis: unbothered, tolerant of everything, at peace.
  Whatever else Pixel Pet does, **it must never add stress to someone's day**.
- Reversing this needs a superseding ADR that explains what changed about the
  argument — not just that the feature would be popular.
