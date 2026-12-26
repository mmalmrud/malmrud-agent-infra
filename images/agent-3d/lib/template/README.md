# @NAME@

## Specification
Write the agreed requirements here before modelling.

| Item | Value (mm) | Source (user / assumed) |
|---|---|---|
| Outside size X x Y x Z | 60 x 40 x 20 | assumed |
| Minimum wall | 1.2 | assumed |

Printer bed: 256 x 256 x 256. Material: PLA/PETG. Nozzle: 0.4.

## Build
    cad-export @NAME@.py
    cad-render out/@NAME@.stl renders/@NAME@.png
    cad-check out/@NAME@.stl --expect 60x40x20

## Print notes
Orientation, supports, material and anything the user must know.
