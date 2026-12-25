"""Exercise the real API, or verify that a previous request survived replacement."""
import argparse
import json
import os
import time
import uuid
from urllib import request, error, parse


# 認証情報を付けたリクエストが別の URL に自動転送されるのを防ぐ。
class NoRedirect(request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("base", help="HTTPS distribution URL or http://127.0.0.1:8080")
    parser.add_argument("--verify", type=int, help="read a prior smoke ticket without writing")
    args = parser.parse_args()
    base = args.base.rstrip("/")
    url = parse.urlsplit(base)
    require(url.scheme == "https" or (url.scheme == "http" and url.hostname in {"localhost", "127.0.0.1"}),
            "Use TLS outside localhost")
    opener = request.build_opener(NoRedirect)

    # 拒否されるべき操作もテストするため、呼び出しごとに期待する HTTP ステータスを指定する。
    def api(path, token=None, method="GET", body=None, expected=200):
        headers = {"Content-Type": "application/json"}
        if token:
            headers["Authorization"] = "Bearer " + token
        req = request.Request(base + "/api/" + path, method=method, headers=headers,
                              data=None if body is None else json.dumps(body).encode())
        try:
            reply = opener.open(req, timeout=15)
        except error.HTTPError as exc:
            reply = exc
        with reply:
            require(reply.status == expected, f"{method} {path} expected {expected}, got {reply.status}")
            return json.load(reply) if expected < 300 else None

    def login(user):
        return api("auth/login", method="POST", body={
            "username": user, "password": os.environ[user.upper() + "_PASSWORD"]
        })["token"]

    start = time.monotonic()
    # アプリの応答を確認した後、未認証のアクセスと無効なトークンが拒否されるか試す。
    health = api("health")
    require(health["status"] == "UP", "health failed")
    api("tickets", expected=401)
    api("tickets", "invalid", expected=401)
    employee = login("employee")
    # --verify では新規登録せず、再起動や移行の前に完了した依頼と履歴を読み直す。
    if args.verify:
        previous = api(f"tickets/{args.verify}", employee)
        require(previous["ticket"]["title"].startswith("Smoke ") and
                previous["ticket"]["status"] == "DONE" and len(previous["history"]) == 3,
                "stored ticket or history mismatch")
        print(f"PASS read id={args.verify} release={health['version']}")
        return
    operator = login("operator")
    title = "Smoke " + uuid.uuid4().hex
    body = dict(title=title, category="EBS", environment="DEV", details="20 GiB → 40 GiB")
    # 入力エラーは 400、権限不足は 403、正常な登録は 201 を期待する。
    api("tickets", employee, "POST", dict(body, title="   "), 400)
    api("tickets", operator, "POST", body, 403)
    ticket = api("tickets", employee, "POST", body, 201)["ticket"]
    key = ticket["id"]
    require(ticket["status"] == "OPEN", "wrong initial status")
    require(any(t["id"] == key and t["title"] == title for t in api("tickets", employee)), "missing ticket")
    # 状態変更は運用担当者だけに許可する。手順の飛ばしや重複は 409 になることを確認する。
    path = f"tickets/{key}/status"
    api(path, employee, "PATCH", {"status": "WORKING"}, 403)
    api(path, operator, "PATCH", {"status": "DONE"}, 409)
    api(path, operator, "PATCH", {"status": "WORKING"})
    api(path, operator, "PATCH", {"status": "WORKING"}, 409)
    api(path, operator, "PATCH", {"status": "DONE"})
    # 最後に社員として読み直し、対応の順番と各操作の担当者まで照合する。
    detail = api(f"tickets/{key}", employee)
    require(detail["details"] == body["details"], "details mismatch")
    require([(e["status"], e["actor"]) for e in detail["history"]] ==
            [("OPEN", "employee"), ("WORKING", "operator"), ("DONE", "operator")], "invalid history")
    print(f"PASS id={key} release={health['version']} elapsed={time.monotonic()-start:.2f}s")


if __name__ == "__main__":
    main()
