"""Build a reproducible Lambda zip. Requires Python 3.10+ and internet access."""
import ssl
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path
from urllib.request import urlopen

root = Path(__file__).resolve().parents[1]
output = root / ".build" / "init.zip"
output.parent.mkdir(exist_ok=True)

with tempfile.TemporaryDirectory() as folder:
    stage = Path(folder)
    subprocess.run([sys.executable, "-m", "pip", "install", "--only-binary=:all:",
                    "--no-compile", "--no-deps", "--target", folder, "PyMySQL==1.1.2"], check=True)
    with urlopen("https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem", timeout=30) as res:
        ca = res.read()
    ssl.create_default_context(cadata=ca.decode("ascii"))
    (stage / "global-bundle.pem").write_bytes(ca)
    for name in ("initialize.py", "schema.sql"):
        (stage / name).write_bytes((root / "database" / name).read_bytes())
    with zipfile.ZipFile(output, "w") as bundle:
        for path in sorted(stage.rglob("*")):
            if path.is_file() and not any(part.endswith(".dist-info") for part in path.parts):
                key = path.relative_to(stage).as_posix()
                member = zipfile.ZipInfo(key)
                member.create_system = 3
                member.external_attr = 0o100644 << 16
                bundle.writestr(member, path.read_bytes(), compress_type=zipfile.ZIP_DEFLATED)
print(output.name)
