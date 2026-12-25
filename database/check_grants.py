"""Exercise the init SQL twice on the fresh MySQL service in CI."""
import os
from initialize import initialize
import pymysql

if os.environ.get("GITHUB_ACTIONS") != "true":
    raise SystemExit("Only run against the ephemeral CI service")
# Only this loopback service uses MySQL's self-signed certificate.
connection = dict(host="127.0.0.1", database="opsdesk", ssl={"check_hostname": False})
with pymysql.connect(**connection, user="root", password="ci-bootstrap-only") as db:
    for _ in range(2):
        initialize(db, os.environ["DB_PASSWORD"])

with pymysql.connect(**connection, user="portal", password=os.environ["DB_PASSWORD"]) as db:
    with db.cursor() as cur:
        try:
            cur.execute("DELETE FROM ticket_history WHERE 1 = 0")
        except pymysql.MySQLError as exc:
            if exc.args[0] != 1142:
                raise
        else:
            raise SystemExit("Runtime role has unexpected delete permission")
print("Schema bootstrap repeated, runtime DELETE denied")
