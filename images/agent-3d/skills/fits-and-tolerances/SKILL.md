---
name: fits-and-tolerances
description: Clearances for mating printed parts, holes, screws, inserts, lids and snap fits. Use whenever a part must fit another part or a purchased item.
---

# Fits and tolerances (FDM starting values, mm)

| Fit | Clearance per side |
|---|---|
| Press fit | 0.0 to 0.1 |
| Snug, removable | 0.15 |
| Sliding, lids | 0.2 to 0.3 |
| Loose, or large parts | 0.3 to 0.5 |

- Holes print undersized: add about 0.2 to 0.4 to the diameter.
- Screw clearance holes: M2 2.4, M2.5 2.9, M3 3.4, M4 4.5, M5 5.5.
- Heat-set inserts and bought parts: use the maker's or the user's dimensions; ask if unknown.

## Criteria
- Every clearance is a named parameter.
- Mating parts, placed as assembled, do not overlap, except intended snap or press interference.
- Snap features deflect without breaking: long thin beam, small catch (0.3 to 0.6), lead-in angle, rounded root.
- Threads below M5 are not printed; use inserts, nuts or self-tapping screws.

## Pitfalls
- Elephant foot on the first layer spoils fits: chamfer bed edges.
- Accuracy differs between printers and materials. For a critical fit, offer a small test coupon first.
