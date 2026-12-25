"""Build a reproducible Lambda zip. Requires Python 3.10+ and internet access."""
import ssl
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path
from urllib.request import urlopen

root = Path(__file__).resolve().parents[1]
# ルートの main.tf が database モジュールに渡す初期化用 ZIP の出力先。
output = root / ".build" / "init.zip"
output.parent.mkdir(exist_ok=True)

with tempfile.TemporaryDirectory() as folder:
    stage = Path(folder)
    # Lambda から MySQL に接続するため、PyMySQL を一時ディレクトリにインストールする。
    subprocess.run([sys.executable, "-m", "pip", "install", "--only-binary=:all:",
                    "--no-compile", "--no-deps", "--target", folder, "PyMySQL==1.1.2"], check=True)
    # RDS の CA 証明書を取得し、証明書として読み込めることを確認してから同梱する。
    with urlopen("https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem", timeout=30) as res:
        ca = res.read()
    ssl.create_default_context(cadata=ca.decode("ascii"))
    (stage / "global-bundle.pem").write_bytes(ca)
    # Lambda の入口と、ローカルの MySQL でも使うテーブル定義を同じ階層に置く。
    for name in ("initialize.py", "schema.sql"):
        (stage / name).write_bytes((root / "database" / name).read_bytes())
    # 同じ内容なら ZIP のハッシュが変わりにくいよう、格納順とファイル属性をそろえる。
    with zipfile.ZipFile(output, "w") as bundle:
        for path in sorted(stage.rglob("*")):
            if path.is_file() and not any(part.endswith(".dist-info") for part in path.parts):
                key = path.relative_to(stage).as_posix()
                member = zipfile.ZipInfo(key)
                member.create_system = 3
                member.external_attr = 0o100644 << 16
                bundle.writestr(member, path.read_bytes(), compress_type=zipfile.ZIP_DEFLATED)
print(output.name)
