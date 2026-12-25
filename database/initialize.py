"""Runs only on database initialization or a schema package change."""
import json
import os
import secrets
import ssl
from pathlib import Path

import pymysql


def handler(event, context):
    if event != {"task": "initialize"}:
        raise ValueError("Unexpected initialization task")
    import boto3
    sm = boto3.client("secretsmanager")
    master = json.loads(sm.get_secret_value(SecretId=os.environ["MASTER"])["SecretString"])
    runtime = os.environ["RUNTIME"]
    try:
        app = json.loads(sm.get_secret_value(SecretId=runtime)["SecretString"])
    except sm.exceptions.ResourceNotFoundException:
        app = {key: secrets.token_hex(24) for key in
               ("DB_PASSWORD", "EMPLOYEE_PASSWORD", "OPERATOR_PASSWORD", "JWT_SECRET")}
        sm.put_secret_value(SecretId=runtime, SecretString=json.dumps(app))

    tls = ssl.create_default_context(cafile="global-bundle.pem")
    with pymysql.connect(host=os.environ["DB_HOST"], user=master["username"], password=master["password"],
                         database="opsdesk", ssl=tls, connect_timeout=10, read_timeout=15) as db:
        initialize(db, app["DB_PASSWORD"])
    return {"initialized": True}


def initialize(db, password):
    with db.cursor() as cur:
        # The repository schema contains only standalone CREATE TABLE statements.
        for statement in Path(__file__).with_name("schema.sql").read_text().split(";"):
            if statement.strip():
                cur.execute(statement)
        cur.execute("CREATE USER IF NOT EXISTS 'portal'@'%%' IDENTIFIED BY %s REQUIRE SSL", (password,))
        cur.execute("ALTER USER 'portal'@'%%' IDENTIFIED BY %s REQUIRE SSL", (password,))
        cur.execute("GRANT SELECT, INSERT, UPDATE (username) ON opsdesk.users TO 'portal'@'%'")
        cur.execute("GRANT SELECT, INSERT, UPDATE (status) ON opsdesk.tickets TO 'portal'@'%'")
        cur.execute("GRANT SELECT, INSERT ON opsdesk.ticket_history TO 'portal'@'%'")
    db.commit()
