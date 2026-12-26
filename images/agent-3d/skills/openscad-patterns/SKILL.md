---
name: openscad-patterns
description: Principles and pitfalls for OpenSCAD models. Use when the user wants OpenSCAD, or when working on an existing .scad file.
---

# OpenSCAD modelling

## Aim for
- All parameters at the top; derived values computed from them.
- One module per printable part, and one part per exported file.
- Parts placed in print orientation, resting on z=0.
- Curve resolution set high enough for the final export, especially on holes and mating surfaces.

## Pitfalls
- Coincident faces in a difference leave artefacts. Make cutters overshoot.
- Unioned parts that only touch give non-manifold results. Overlap them.
- Circles are polygons inside the true radius, so holes come out undersized. Compensate where fit matters.
- Variables are fixed per scope; they cannot be reassigned step by step.
- Complex boolean and hull operations render very slowly with this OpenSCAD version.
- OpenSCAD produces no STEP. Use build123d if the user needs STEP or further CAD editing.
- Treat warnings in the output as errors.
- The installed release is old (2021.01); newer language features may be missing.
