---
name: export-and-render
description: Requirements for exported files and preview renders. Use when producing STEP, STL or 3MF files or images of a model, or reading files the user supplied.
---

# Export and render

## Files
- STEP: exact geometry, for further CAD work.
- STL and 3MF: for slicing. STL carries no units; it must be in millimetres.
- One printable part per file, with a name that says which part it is.
- Outputs are generated from the current source, never edited by hand.

## Acceptance
- Curved surfaces look smooth at print size; mating surfaces are not visibly faceted.
- Exported sizes match the model and the spec.
- Every part has renders showing isometric, top, front and side views, and angled views of the other sides.
- Internal features (cavities, grooves, snaps, blind holes) are also shown in a section.
- Openings and cutouts are confirmed in an angled or section view.

## Looking at renders
Open each image and check:
- every requested feature is present, on the correct side and face;
- nothing is mirrored, floating, detached or missing;
- proportions agree with the stated dimensions.

A render shows shape, not size or integrity. It does not replace the printability check.

## Pitfalls
- Stale images after a source change.
- Export, render and view are sequential: don't start one before the previous one has finished.
- Head-on views hide depth: a pocket, a through hole and a raised area can look alike.
- A part that is wrong only on a hidden side.
- User-supplied meshes in other units (inches, metres) or with holes: check size and integrity first.
