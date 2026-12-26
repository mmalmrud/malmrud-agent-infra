"""@NAME@: parametric part. All dimensions are in millimetres.

Run:  cad-export @NAME@.py
"""
from build123d import *

# ---- PARAMETERS (change these, not the code below) ----
LENGTH = 60.0          # outside size in X
WIDTH = 40.0           # outside size in Y
HEIGHT = 20.0          # outside size in Z
WALL = 2.0             # side wall thickness (>= 1.2)
FLOOR = 2.0            # bottom thickness
CORNER_RADIUS = 4.0    # rounded vertical edges
BOTTOM_CHAMFER = 0.6   # hides "elephant foot" on the first layer

# ---- derived values ----
assert WALL >= 1.2 and FLOOR >= 1.2, "walls and floor must be at least 1.2 mm"
assert CORNER_RADIUS > WALL, "CORNER_RADIUS must be larger than WALL"

# ---- model (print orientation: open side up, bottom at z=0) ----
with BuildPart() as part:
    with BuildSketch():
        RectangleRounded(LENGTH, WIDTH, CORNER_RADIUS)
    extrude(amount=HEIGHT)
    chamfer(part.faces().sort_by(Axis.Z)[0].edges(), BOTTOM_CHAMFER)

    with BuildSketch(Plane.XY.offset(FLOOR)):
        RectangleRounded(LENGTH - 2 * WALL, WIDTH - 2 * WALL, CORNER_RADIUS - WALL)
    extrude(amount=HEIGHT - FLOOR, mode=Mode.SUBTRACT)

result = part.part
# Several printable parts: result = {"box": box, "lid": lid}
