"""Shared code for the cad-* helper commands."""

import os
import subprocess
import sys
import tempfile
from pathlib import Path

MESH_SUFFIXES = {".stl", ".3mf", ".obj", ".ply"}
STEP_SUFFIXES = {".step", ".stp"}


class CadError(Exception):
    """An error with a message meant for the user (no traceback)."""


def run_cli(prog, main):
    """Run main(); report errors without a traceback and exit 2."""
    try:
        sys.exit(main() or 0)
    except CadError as exc:
        print(f"{prog}: error: {exc}", file=sys.stderr)
        sys.exit(2)
    except Exception as exc:  # anything unexpected: still one readable line
        print(f"{prog}: error: {type(exc).__name__}: {exc}", file=sys.stderr)
        sys.exit(2)


def require_file(path):
    path = Path(path)
    if not path.is_file():
        raise CadError(f"file not found: {path}")
    return path


def scad_to_stl(scad, stl):
    """Render an OpenSCAD source to STL (no display needed)."""
    proc = subprocess.run(
        ["openscad", "-o", str(stl), "--export-format", "binstl", str(scad)],
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0 or not Path(stl).is_file() or os.path.getsize(stl) == 0:
        lines = [l for l in proc.stderr.splitlines() if l.startswith(("ERROR", "WARNING", "Current top"))]
        raise CadError("openscad failed on %s:\n%s" % (scad, "\n".join(lines) or proc.stderr.strip()))


def load_mesh(path):
    """Load STL/3MF/OBJ/PLY, STEP or SCAD as one trimesh.Trimesh with merged vertices."""
    import trimesh

    path = require_file(path)
    suffix = path.suffix.lower()
    with tempfile.TemporaryDirectory() as tmp:
        source = path
        if suffix == ".scad":
            source = Path(tmp) / "model.stl"
            scad_to_stl(path, source)
        elif suffix in STEP_SUFFIXES:
            from build123d import export_stl, import_step

            source = Path(tmp) / "model.stl"
            try:
                shape = import_step(str(path))
                ok = export_stl(shape, str(source), tolerance=0.01, angular_tolerance=0.2)
            except Exception as exc:
                raise CadError(f"cannot read STEP file {path}: {exc}") from exc
            if not ok:
                raise CadError(f"cannot tessellate STEP file {path}")
        elif suffix not in MESH_SUFFIXES:
            raise CadError(f"unsupported file type '{suffix}' (use .stl .3mf .obj .ply .step .stp .scad)")
        try:
            mesh = trimesh.load(str(source), force="mesh")
        except Exception as exc:
            raise CadError(f"cannot load {path}: {exc}") from exc
    if len(getattr(mesh, "faces", [])) == 0:
        raise CadError(f"{path} contains no triangles")
    mesh.merge_vertices()
    return mesh
