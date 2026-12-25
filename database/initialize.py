"""Runs only on database initialization or a schema package change."""
import json
import os
import secrets
import ssl
from pathlib import Path

import pymysql


# Terraform の aws_lambda_invocation が呼び出す入口。初期化の結果を呼び出し元に返す。
def handler(event, context):
    if event != {"task": "initialize"}:
        raise ValueError("Unexpected initialization task")
    import boto3
    sm = boto3.client("secretsmanager")
    # MASTER と RUNTIME はシークレットの ARN。DB 管理者の認証情報とアプリ用の値を分ける。
    master = json.loads(sm.get_secret_value(SecretId=os.environ["MASTER"])["SecretString"])
    runtime = os.environ["RUNTIME"]
    # 再実行時は保存済みの値を使い、初回はパスワードと JWT 署名鍵を生成して保存する。
    try:
        app = json.loads(sm.get_secret_value(SecretId=runtime)["SecretString"])
    except sm.exceptions.ResourceNotFoundException:
        app = {key: secrets.token_hex(24) for key in
               ("DB_PASSWORD", "EMPLOYEE_PASSWORD", "OPERATOR_PASSWORD", "JWT_SECRET")}
        sm.put_secret_value(SecretId=runtime, SecretString=json.dumps(app))

    # scripts/package_db.py が ZIP に同梱した CA 証明書で RDS の証明書を検証する。
    tls = ssl.create_default_context(cafile="global-bundle.pem")
    with pymysql.connect(host=os.environ["DB_HOST"], user=master["username"], password=master["password"],
                         database="opsdesk", ssl=tls, connect_timeout=10, read_timeout=15) as db:
        initialize(db, app["DB_PASSWORD"])
    # Terraform 側は initialized が true になったことを確認してから EC2 の起動に進む。
    return {"initialized": True}


def initialize(db, password):
    with db.cursor() as cur:
        # schema.sql は単純な CREATE TABLE 文だけを想定している。文中にセミコロンを含む SQL には対応しない。
        for statement in Path(__file__).with_name("schema.sql").read_text().split(";"):
            if statement.strip():
                cur.execute(statement)
        # portal がすでに存在する場合も、保存済みのパスワードと TLS 接続の条件を反映する。
        cur.execute("CREATE USER IF NOT EXISTS 'portal'@'%%' IDENTIFIED BY %s REQUIRE SSL", (password,))
        cur.execute("ALTER USER 'portal'@'%%' IDENTIFIED BY %s REQUIRE SSL", (password,))
        # 依頼は状態だけ更新できるようにし、対応履歴には参照と追記だけを許可する。
        cur.execute("GRANT SELECT, INSERT, UPDATE (username) ON opsdesk.users TO 'portal'@'%'")
        cur.execute("GRANT SELECT, INSERT, UPDATE (status) ON opsdesk.tickets TO 'portal'@'%'")
        cur.execute("GRANT SELECT, INSERT ON opsdesk.ticket_history TO 'portal'@'%'")
    db.commit()
