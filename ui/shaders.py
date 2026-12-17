#!/usr/bin/env python3
"""Rebuild the embedded GLES and Metal shaders from ui/shaders.glsl."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess

here = Path(__file__).resolve().parent
compiler = os.getenv("SOKOL_SHDC") or shutil.which("sokol-shdc") or here.parent / "friends-app/build/sokol-shdc"
compiler = Path(compiler).resolve()
if not compiler.is_file():
    raise SystemExit("Set SOKOL_SHDC to the sokol-shdc executable.")
args = ["-i", "shaders.glsl", "-o", "shaders.h", "-l", "metal_sim:metal_ios:glsl300es"]
subprocess.run([compiler, *args], cwd=here, check=True)

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

(here / "shaders.json").write_text(json.dumps({
    "source_sha256": digest(here / "shaders.glsl"),
    "header_sha256": digest(here / "shaders.h"),
    "compiler_sha256": digest(compiler),
    "command": "sokol-shdc " + " ".join(args),
}, indent=2) + "\n")
