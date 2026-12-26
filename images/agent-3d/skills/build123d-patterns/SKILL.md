---
name: build123d-patterns
description: Principles and pitfalls for parametric modelling with build123d. Use when writing or changing a build123d Python model.
---

# build123d modelling

## Aim for
- A script that rebuilds the whole model from the parameters at the top.
- A variable named `result`: one shape, or a dict of named shapes for several printable parts.
- Guards (asserts) for parameter combinations that would give a broken or unprintable part.
- Each part placed in its print orientation, resting on z=0.
- Features positioned relative to parameters or existing geometry, not to copied numbers.

## Order of work
Main bodies, then additions and cuts, then holes, then chamfers and fillets.

## Pitfalls
- A failed fillet or chamfer usually means the radius is too large for the adjacent faces or wall.
- Selecting edges or faces by list position breaks when parameters change; select by geometry.
- Boolean operands that only touch along a face or edge can give several bodies or a non-manifold mesh. Overlap them.
- Cuts that end exactly on a surface can leave a zero-thickness skin. Extend them past it.
- A sketch or face alone is not a solid.
- Check the API of the installed version instead of relying on memory; it differs between releases.
- CadQuery is not installed; do not mix in its API.
