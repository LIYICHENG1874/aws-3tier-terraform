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
    project = "opsdesk-migration-" + secrets.token_hex(8)
    print(f"Disposable Compose project: {project}", flush=True)
    env = dict(os.environ, COMPOSE_DISABLE_ENV_FILE="1", MIGRATION_DB_HOST="db",
               DB_PASSWORD=secrets.token_hex(24), JWT_SECRET=secrets.token_hex(32),
               EMPLOYEE_PASSWORD=secrets.token_hex(24), OPERATOR_PASSWORD=secrets.token_hex(24))

    def compose(*args, data=None, capture=False):
        command = ["docker", "compose", "-p", project, "-f", "compose.yaml",
                   "-f", "compose.migration.yaml", *args]
        return subprocess.run(command, cwd=ROOT, env=env, check=True,
                              input=data, capture_output=capture).stdout

    def client(host, tool, *options, data=None):
        # Keep credentials and SQL out of command arguments and CI logs.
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
        # MySQL batch mode escapes tabs and newlines. Compare every field in key order.
        return {table: query(host, f"SELECT * FROM {table} ORDER BY {key};")
                for table, key in TABLES.items()}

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

    # Fail before creating resources if the Compose version cannot parse !override.
    compose("config", "--quiet")
    try:
        compose("up", "--build", "--wait", "--wait-timeout", "180", "db", "target", "api")
        exercise_api()
        compose("stop", "api")
        before = snapshot("db")
        if any(snapshot("target").values()):
            raise RuntimeError("Import refused: target is not empty")
        if not all(before.values()):
            raise RuntimeError("Incomplete source fixture")
        ticket_id = query("db", "SELECT id FROM tickets ORDER BY id LIMIT 1;")[0].decode()

        dump = client("db", "mysqldump", "--single-transaction", "--no-create-info",
                      "--no-tablespaces", "--set-gtid-purged=OFF", "--skip-triggers",
                      "--skip-add-locks", "--skip-disable-keys", "--complete-insert",
                      "opsdesk", *TABLES)
        client("target", "mysql", "opsdesk", data=dump)
        compare(before, snapshot("target"))
        print("PASS identical rows and valid references:",
              " ".join(f"{name}={len(rows)}" for name, rows in before.items()), flush=True)

        # A stale connection to the old DB must not make this test pass.
        compose("stop", "db")
        env["MIGRATION_DB_HOST"] = "target"
        compose("up", "-d", "--no-deps", "--force-recreate", "api")
        exercise_api(ticket_id)
        after = snapshot("target")
        for table, added in (("users", 0), ("tickets", 1), ("ticket_history", 3)):
            original = before[table]
            if after[table][:len(original)] != original or len(after[table]) != len(original) + added:
                raise RuntimeError(f"{table}: unexpected change after writing to target")
        print("PASS migration: old ticket readable, new ticket completed on target")
    finally:
        compose("down", "--volumes", "--rmi", "local")


if __name__ == "__main__":
    main()
