---
name: printability-checks
description: Acceptance criteria for a printable FDM part and how to judge check warnings. Use before reporting any model as done.
---

# Printability

## Criteria (0.4 mm nozzle unless told otherwise)
- Watertight, manifold, one body.
- Fits the bed in print orientation, resting on z=0.
- Walls and floors at least 1.2; load-bearing walls 2 or more.
- Features at least 0.8 wide; embossed or engraved detail at least 0.5 deep, text strokes at least 0.8 wide.
- Overhangs at most 45 degrees from vertical; unsupported bridges short (about 10 or less).
- Enough flat contact with the bed that the part will not tip or warp off.

## Judging warnings
- Thin walls: look where it is. A real thin wall must be fixed; a sharp edge, chamfer tip or lettering may be acceptable.
- Overhangs: a short bridge or a small hole top is usually fine; a large flat ceiling or a long unsupported lip is not.
- Several bodies: almost always a modelling error.
- Accepted warnings are listed in the report, with the reason.

## Limits of the automatic check
Wall and overhang results are sampled estimates. It does not judge strength, warping, adhesion, tolerances or whether
the part does its job. Judge those yourself and say what needs a test print.
