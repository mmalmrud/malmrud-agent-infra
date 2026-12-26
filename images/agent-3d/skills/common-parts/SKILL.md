---
name: common-parts
description: Design requirements and pitfalls for boxes, enclosures with lids, standoffs and brackets. Use when designing one of these.
---

# Common parts

## Box or enclosure
- Ask: inside or outside dimensions, contents, openings, mounting, lid type.
- Leave at least 0.5 around contents, plus room for cables and connectors.
- Openings match connector positions measured from a stated reference.

## Lid
- Types: friction lip, snap, screws, sliding. Screws for frequent opening or load.
- Lip engagement of a few millimetres, with clearance and a lead-in chamfer; a way to pry it open.
- Lid and box are separate parts; the lid usually prints upside down, outer face on the bed.

## Standoffs and bosses
- Positions come from the board's drawing or the user's measurements, never a guess.
- Boss diameter at least twice the screw diameter, joined to floor or wall, hole depth matching the screw or insert.

## Brackets
- Ask for the load and the fixing method.
- Gussets or fillets in inner corners; thickness at least 3 for load-bearing arms.
- Screw holes reachable with a driver, with enough material around them (about one diameter).
- Print so that layers do not split at the bend.

A worked box with a snap lid is in `/opt/cad-examples/`.
