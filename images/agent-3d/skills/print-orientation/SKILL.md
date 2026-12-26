---
name: print-orientation
description: Choosing how a part lies on the print bed. Use when starting a design and when overhang or strength problems appear.
---

# Print orientation

## Choose so that
- the largest flat face is on the bed;
- few or no supports are needed, and none on mating or visible surfaces;
- the main load runs along the layers, not pulling them apart (layers are the weak direction);
- holes that must be round have a vertical axis;
- the footprint is stable for the height.

## Remedies for overhangs
Reorient, replace a horizontal ledge with a 45 degree chamfer, use a pointed or teardrop top for horizontal holes,
split into parts that each print flat, or accept supports and tell the user.

## Report
State each part's orientation, whether it needs supports, and any recommended setting (walls, infill, material).
The exported files must already be in that orientation.
