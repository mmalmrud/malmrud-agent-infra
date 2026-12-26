---
name: cad-review-checklist
description: Checklist for reviewing someone else's 3D model. Use when you are the reviewer of CAD work.
---

# CAD review

Verify independently from the source. Do not edit the work; report APPROVED or a concrete list of issues.

- [ ] The specification exists, and matches what was asked; assumptions are stated.
- [ ] The source exports without errors to fresh files.
- [ ] Delivered STEP, STL and 3MF match the source (not stale).
- [ ] Every part passes the printability check; each warning is fixed or justified.
- [ ] Each dimension in the spec is verified, including hole positions, not only the outer size.
- [ ] Renders from all views, and sections for internal features, show the requested shape, not mirrored.
- [ ] Openings, cutouts and pockets are confirmed in angled or section views: present, on the right face, through or blind as specified.
- [ ] Every snap or flexure feature has a strain or flex estimate that states the assumed material and its limit, and stays within it. Recompute it; a missing estimate is an issue.
- [ ] Mating parts: clearance present, no unintended overlap when assembled, can actually be put together.
- [ ] Orientation is printable and stated; supports are declared.
- [ ] Parameters are at the top; changing a main dimension still builds a valid part.
- [ ] The README covers parameters, orientation, settings and what needs a test print.

For each issue give the check, the value found, the value required and where it is.
