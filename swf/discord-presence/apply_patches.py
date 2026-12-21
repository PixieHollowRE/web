import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

BASE = Path(__file__).resolve().parent
INPUT = BASE / "mmo.original.swf"
OUTPUT = BASE.parent / "mmo.swf"
SCRIPT = BASE / "TeleportManager.as"

def run(command):
    subprocess.run(command, check=True)


def main():
    ffdec = Path(sys.argv[1] if len(sys.argv) > 1 else os.environ.get("FFDEC_JAR", "ffdec.jar")).resolve()

    with tempfile.TemporaryDirectory() as temp:
        tempPath = Path(temp)
        exportDir = tempPath / "export"
        patchDir = tempPath / "patch"
        exportDir.mkdir()
        patchDir.mkdir()

        run([
            "java", "-jar", str(ffdec),
            "-export", "script", str(exportDir), str(INPUT),
        ])

        exported = next(exportDir.rglob(SCRIPT.name))
        target = patchDir / exported.relative_to(exportDir)
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(SCRIPT, target)

        run([
            "java", "-jar", str(ffdec),
            "-importScript", str(INPUT), str(OUTPUT), str(patchDir),
        ])


if __name__ == "__main__":
    main()
