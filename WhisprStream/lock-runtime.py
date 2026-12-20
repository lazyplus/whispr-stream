"""Run with the target standalone Python on Apple Silicon. Review the resulting lock."""
import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
major, minor = sys.version_info[:2]
if (major, minor) < (3, 12):
    sys.exit("CPython 3.12+ required")
suffix = "" if (major, minor) == (3, 12) else f"-cp{major}{minor}"
lock = root / f"requirements-macos-arm64{suffix}.lock"
with tempfile.TemporaryDirectory() as directory:
    subprocess.run([sys.executable, "-m", "pip", "download", "--only-binary=:all:",
                    "--platform", "macosx_14_0_arm64", "-r", str(root / "requirements-macos-arm64.txt"),
                    "-d", directory], check=True)
    rows = []
    for wheel in Path(directory).glob("*.whl"):
        name, version, *_ = wheel.name.split("-")
        digest = hashlib.sha256(wheel.read_bytes()).hexdigest()
        rows.append(f"{name.lower().replace('_', '-')}=={version} --hash=sha256:{digest}")
    if not rows:
        sys.exit("No wheels resolved")
    lock.write_text(f"# CPython {major}.{minor} macOS arm64. Review before use.\n" + "\n".join(sorted(rows)) + "\n")
