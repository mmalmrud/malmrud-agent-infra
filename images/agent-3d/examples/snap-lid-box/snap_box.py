"""Electronics-style box with a snap-on lid. All dimensions in millimetres.

Run:  cad-export snap_box.py   (writes out/snap_box-box.* and out/snap_box-lid.*)

The box prints open side up. The lid prints outer face down, lip up. No supports.
"""
from build123d import *

# ---- PARAMETERS ----
LENGTH = 70.0            # outside size in X
WIDTH = 45.0             # outside size in Y
BOX_HEIGHT = 25.0        # box without lid
WALL = 2.4               # box side wall
FLOOR = 2.0              # box bottom
CORNER_RADIUS = 5.0      # outer vertical edges
CHAMFER = 0.6            # bed edges of both parts

LID_THICKNESS = 2.0      # lid top plate
LIP_DEPTH = 7.0          # how far the lip reaches into the box
LIP_WALL = 1.4           # lip thickness
CLEARANCE = 0.2          # per side, between lip and box wall

SNAP_LENGTH = 30.0       # length of each snap ridge (on both long sides)
SNAP_PROTRUSION = 0.6    # ridge height above the lip face (catch = this - CLEARANCE)
SNAP_HALF_HEIGHT = 0.7   # half of the ridge's size in Z (keeps the flanks under 45 deg)
SNAP_BELOW_RIM = 4.5     # ridge centre below the box rim when closed
GROOVE_DEPTH = 0.5       # groove into the box wall
GROOVE_HALF_HEIGHT = 0.65

NOTCH_WIDTH = 14.0       # fingernail notch for opening, on one short side
NOTCH_DEPTH = 1.5

# ---- derived values and guards ----
INNER_LENGTH = LENGTH - 2 * WALL
INNER_WIDTH = WIDTH - 2 * WALL
INNER_RADIUS = CORNER_RADIUS - WALL
LIP_LENGTH = INNER_LENGTH - 2 * CLEARANCE
LIP_WIDTH = INNER_WIDTH - 2 * CLEARANCE
TONGUE_LENGTH = SNAP_LENGTH + 4.0

assert INNER_RADIUS > CLEARANCE, "CORNER_RADIUS must exceed WALL + CLEARANCE"
assert WALL - GROOVE_DEPTH >= 1.2, "the groove leaves too little wall"
assert SNAP_PROTRUSION - CLEARANCE <= GROOVE_DEPTH, "the groove is too shallow for the ridge"
assert TONGUE_LENGTH < INNER_LENGTH - 2 * INNER_RADIUS, "SNAP_LENGTH is too long"
assert SNAP_BELOW_RIM + SNAP_HALF_HEIGHT < LIP_DEPTH < BOX_HEIGHT - FLOOR, "check LIP_DEPTH"


def ridge(y_face, z, sign, protrusion, half_height, length):
    """Triangular bar along X: base on the plane y = y_face, tip towards sign * Y."""
    overlap = 0.05  # reaches into its base so that booleans merge cleanly
    k = (protrusion + overlap) / protrusion
    with BuildSketch(Plane.YZ.offset(-length / 2)) as profile:
        Polygon(
            (y_face - sign * overlap, z - half_height * k),
            (y_face + sign * protrusion, z),
            (y_face - sign * overlap, z + half_height * k),
            align=None,
        )
    return extrude(profile.sketch, amount=length, dir=(1, 0, 0))


# ---- box (open side up, bottom at z=0) ----
with BuildPart() as box_builder:
    with BuildSketch():
        RectangleRounded(LENGTH, WIDTH, CORNER_RADIUS)
    extrude(amount=BOX_HEIGHT)
    chamfer(box_builder.faces().sort_by(Axis.Z)[0].edges(), CHAMFER)
    with BuildSketch(Plane.XY.offset(FLOOR)):
        RectangleRounded(INNER_LENGTH, INNER_WIDTH, INNER_RADIUS)
    extrude(amount=BOX_HEIGHT - FLOOR, mode=Mode.SUBTRACT)
    # notch in the rim
    with Locations((LENGTH / 2 - WALL / 2, 0, BOX_HEIGHT)):
        Box(WALL + 2, NOTCH_WIDTH, 2 * NOTCH_DEPTH, mode=Mode.SUBTRACT)

box = box_builder.part
for side in (-1, 1):
    box -= ridge(side * INNER_WIDTH / 2, BOX_HEIGHT - SNAP_BELOW_RIM, side,
                 GROOVE_DEPTH, GROOVE_HALF_HEIGHT, SNAP_LENGTH + 1.0)

# ---- lid (outer face on the bed, lip up) ----
with BuildPart() as lid_builder:
    with BuildSketch():
        RectangleRounded(LENGTH, WIDTH, CORNER_RADIUS)
    extrude(amount=LID_THICKNESS)
    chamfer(lid_builder.faces().sort_by(Axis.Z)[0].edges(), CHAMFER)
    with BuildSketch(Plane.XY.offset(LID_THICKNESS)):
        RectangleRounded(LIP_LENGTH, LIP_WIDTH, INNER_RADIUS - CLEARANCE)
        RectangleRounded(LIP_LENGTH - 2 * LIP_WALL, LIP_WIDTH - 2 * LIP_WALL,
                         max(INNER_RADIUS - CLEARANCE - LIP_WALL, 0.3), mode=Mode.SUBTRACT)
    extrude(amount=LIP_DEPTH)
    # slits free a flexible tongue on each long side
    for x in (-TONGUE_LENGTH / 2, TONGUE_LENGTH / 2):
        for y in (-LIP_WIDTH / 2, LIP_WIDTH / 2):
            with Locations((x, y, LID_THICKNESS + LIP_DEPTH / 2)):
                Box(1.0, 2 * LIP_WALL + 1, LIP_DEPTH, mode=Mode.SUBTRACT)

lid = lid_builder.part
for side in (-1, 1):
    lid += ridge(side * LIP_WIDTH / 2, LID_THICKNESS + SNAP_BELOW_RIM, side,
                 SNAP_PROTRUSION, SNAP_HALF_HEIGHT, SNAP_LENGTH)

# ---- fit check: closed, the two parts must not overlap ----
closed_lid = lid.rotate(Axis.X, 180).moved(Location((0, 0, BOX_HEIGHT + LID_THICKNESS)))
overlap = box.intersect(closed_lid)
overlap_volume = 0.0 if overlap is None else sum(s.volume for s in overlap.solids())
assert overlap_volume < 0.01, f"lid and box overlap by {overlap_volume:.2f} mm3"

result = {"box": box, "lid": lid}
