"""Build the Colab source bundle from this workspace, excluding builds and models."""
import argparse
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]


def build(out):
    with zipfile.ZipFile(out, "x", zipfile.ZIP_DEFLATED, compresslevel=5) as archive:
        project = ROOT / "llama.cpp-master"
        for path in project.rglob("*"):
            relative = path.relative_to(project)
            if (path.is_file() and not any(p.startswith(("build", ".git", "__pycache__")) for p in relative.parts)
                    and path.suffix.lower() not in (".gguf", ".exe", ".dll", ".a", ".obj")):
                archive.write(path, path.relative_to(ROOT).as_posix())
        for path in (ROOT / "GEMM_final_DSP/ShapeGEMM_V2/model").glob("*.py"):
            archive.write(path, "golden/" + path.name)
        for name in ("replay.cpp", "replay_metrics.py", "export_coefficients.py", "verify_coefficients.py"):
            archive.write(HERE / name, name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    build(parser.parse_args().output)
