# Snap-lid box

A 70 x 45 x 27 mm (closed) box with a snap-on lid. It is the example part and the image's smoke test.

| Parameter | Value (mm) |
|---|---|
| Outside size (box) | 70 x 45 x 25 |
| Wall / floor / lid plate | 2.4 / 2.0 / 2.0 |
| Clearance lip to wall | 0.2 per side |
| Snap catch | 0.4 (ridge 0.6, groove 0.5) |

Print the box open side up and the lid outer face down. No supports. PETG suits the snap tongues better than PLA.
The snap force can only be confirmed by a test print.

    cad-export snap_box.py
    cad-render out/snap_box-box.stl renders/box.png --section x
    cad-check out/snap_box-box.stl --expect 70x45x25
    cad-check out/snap_box-lid.stl --expect 70x45x9
