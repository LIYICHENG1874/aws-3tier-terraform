"""Exercise the init SQL twice on the fresh MySQL service in CI."""
import os
from initialize import initialize
import pymysql

# CI の一時 DB を対象に、Lambda と同じ初期化関数を直接呼び出す。
if os.environ.get("GITHUB_ACTIONS") != "true":
    raise SystemExit("Only run against the ephemeral CI service")
# ホスト名の検証を省くのは、自己署名証明書を使うローカルの CI 用 MySQL に限る。
connection = dict(host="127.0.0.1", database="opsdesk", ssl={"check_hostname": False})
with pymysql.connect(**connection, user="root", password="ci-bootstrap-only") as db:
    # テーブルとユーザーがすでにある状態でも初期化を再実行できるか確かめる。
    for _ in range(2):
        initialize(db, os.environ["DB_PASSWORD"])

with pymysql.connect(**connection, user="portal", password=os.environ["DB_PASSWORD"]) as db:
    with db.cursor() as cur:
        # 対象が 0 行の DELETE で権限だけを試す。権限不足を示す 1142 以外のエラーは失敗とする。
        try:
            cur.execute("DELETE FROM ticket_history WHERE 1 = 0")
        except pymysql.MySQLError as exc:
            if exc.args[0] != 1142:
                raise
        else:
            raise SystemExit("Runtime role has unexpected delete permission")
print("Schema bootstrap repeated, runtime DELETE denied")
