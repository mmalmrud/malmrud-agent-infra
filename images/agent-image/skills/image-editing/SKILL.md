---
name: image-editing
description: Image to image work - edits, variations and inpainting with a mask. Read before changing an existing image.
---
# Editing and inpainting

## Choose the operation
- **Edit** to change style, content or lighting of a whole image.
- **Mask (inpaint)** to change one region and leave the rest.
- **Variations** to explore around an image that is nearly right.

## Requirements
- Say what to change and what must stay.
- A mask is the same size as its source; white is the area to change. Cover the whole object with a small margin, including its shadow or reflection.
- Strength sets how far the result departs from the source: low preserves, high reinvents.
- Never overwrite the source image.

## Check afterwards
- The untouched parts are really unchanged; some backends redraw the whole image even with a mask.
- No seams, or mismatch of light, perspective or grain at the edge of the edit.
- Size and aspect ratio are what was asked for.

## Backend limits
`img backends` shows which can edit and take a mask. Not every model follows a mask exactly.
