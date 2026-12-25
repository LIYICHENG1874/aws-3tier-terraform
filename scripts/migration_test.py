"""Rehearse an offline migration using only disposable Compose services."""
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import time
from urllib import request

ROOT = Path(__file__).resolve().parents[1]
TABLES = {"users": "username", "tickets": "id", "ticket_history": "id"}
# 移行後に申請者や履歴の参照先が失われていないか、対応する行がない件数を調べる。
ORPHANS = """
SELECT COUNT(*) FROM tickets t LEFT JOIN users u ON u.username = t.requester
WHERE u.username IS NULL;
SELECT COUNT(*) FROM ticket_history h
LEFT JOIN tickets t ON t.id = h.ticket_id LEFT JOIN users u ON u.username = h.actor
WHERE t.id IS NULL OR u.username IS NULL;
"""


def compare(before, after):
    for table in TABLES:
        if before[table] != after[table]:
            raise RuntimeError(f"{table}: content differs after import")


def wait_for_api(base):
    deadline = time.monotonic() + 120
    while time.monotonic() < deadline:
        try:
            with request.urlopen(base + "/api/health", timeout=3) as reply:
                if json.load(reply)["status"] == "UP":
                    return
        except OSError:
            pass
        time.sleep(2)
    raise RuntimeError("API readiness timeout")


def main():
    # 通常の開発環境と混ざらないよう、実行ごとに別のプロジェクト名と認証情報を使う。
    project = "opsdesk-migration-" + secrets.token_hex(8)
    print(f"Disposable Compose project: {project}", flush=True)
    env = dict(os.environ, COMPOSE_DISABLE_ENV_FILE="1", MIGRATION_DB_HOST="db",
               DB_PASSWORD=secrets.token_hex(24), JWT_SECRET=secrets.token_hex(32),
               EMPLOYEE_PASSWORD=secrets.token_hex(24), OPERATOR_PASSWORD=secrets.token_hex(24))

    # 基本の Compose 設定に移行用の設定を重ね、移行元 db と移行先 target を同時に動かす。
    def compose(*args, data=None, capture=False):
        command = ["docker", "compose", "-p", project, "-f", "compose.yaml",
                   "-f", "compose.migration.yaml", *args]
        return subprocess.run(command, cwd=ROOT, env=env, check=True,
                              input=data, capture_output=capture).stdout

    def client(host, tool, *options, data=None):
        # パスワードはコンテナ内の環境変数から取得し、SQL は標準入力で渡す。
        return compose("exec", "-T", host, "sh", "-c",
                       'export MYSQL_PWD="$MYSQL_PASSWORD"; exec "$@"', "sh",
                       tool, "-uportal", "--default-character-set=utf8mb4", *options,
                       data=data, capture=True)

    def query(host, sql):
        return client(host, "mysql", "--batch", "--skip-column-names", "opsdesk",
                      data=("SET time_zone = '+00:00';\n" + sql).encode()).splitlines()

    def snapshot(host):
        if query(host, ORPHANS) != [b"0", b"0"]:
            raise RuntimeError(f"{host}: broken requester, actor or ticket reference")
        # 件数だけでなく全列を比較できるよう、各テーブルを主キー順に読み出す。
        return {table: query(host, f"SELECT * FROM {table} ORDER BY {key};")
                for table, key in TABLES.items()}

    # 移行前は依頼を作成する。移行後はその依頼の再取得と、新しい依頼の登録を両方試す。
    def exercise_api(previous_id=None):
        address = compose("port", "api", "8080", capture=True).decode().strip()
        if not address.startswith("127.0.0.1:"):
            raise RuntimeError("Expected a loopback-only API")
        base = "http://" + address
        wait_for_api(base)
        cmd = [sys.executable, "scripts/smoke.py", base]
        if previous_id is not None:
            subprocess.run([*cmd, "--verify", previous_id], cwd=ROOT, env=env, check=True)
        subprocess.run(cmd, cwd=ROOT, env=env, check=True)

    # コンテナを作る前に、使用中の Compose が !override を解釈できるか確認する。
    compose("config", "--quiet")
    try:
        compose("up", "--build", "--wait", "--wait-timeout", "180", "db", "target", "api")
        exercise_api()
        # コピー中にデータが変わらないよう API を停止し、移行先が空であることを確認する。
        compose("stop", "api")
        before = snapshot("db")
        if any(snapshot("target").values()):
            raise RuntimeError("Import refused: target is not empty")
        if not all(before.values()):
            raise RuntimeError("Incomplete source fixture")
        ticket_id = query("db", "SELECT id FROM tickets ORDER BY id LIMIT 1;")[0].decode()

        # テーブルは移行先にもあるため、3 テーブルのデータだけを取り出して移す。
        dump = client("db", "mysqldump", "--single-transaction", "--no-create-info",
                      "--no-tablespaces", "--set-gtid-purged=OFF", "--skip-triggers",
                      "--skip-add-locks", "--skip-disable-keys", "--complete-insert",
                      "opsdesk", *TABLES)
        client("target", "mysql", "opsdesk", data=dump)
        compare(before, snapshot("target"))
        print("PASS identical rows and valid references:",
              " ".join(f"{name}={len(rows)}" for name, rows in before.items()), flush=True)

        # 古い DB を停止し、接続先を変えて API だけを作り直す。--no-deps で移行元の再起動を防ぐ。
        compose("stop", "db")
        env["MIGRATION_DB_HOST"] = "target"
        compose("up", "-d", "--no-deps", "--force-recreate", "api")
        exercise_api(ticket_id)
        after = snapshot("target")
        # 元の行を維持したまま、依頼が 1 件、履歴が 3 件だけ増えたか確認する。
        for table, added in (("users", 0), ("tickets", 1), ("ticket_history", 3)):
            original = before[table]
            if after[table][:len(original)] != original or len(after[table]) != len(original) + added:
                raise RuntimeError(f"{table}: unexpected change after writing to target")
        print("PASS migration: old ticket readable, new ticket completed on target")
    finally:
        # 失敗した場合も、このテスト専用のコンテナとボリュームを片付ける。
        compose("down", "--volumes", "--rmi", "local")


if __name__ == "__main__":
    main()
