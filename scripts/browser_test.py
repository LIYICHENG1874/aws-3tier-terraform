"""Browser acceptance test for a disposable local database."""
import json
import os
from urllib.request import Request, urlopen
import shutil
import uuid
from playwright.sync_api import sync_playwright, expect


def sign_in(page, user):
    page.locator('[name=username]').fill(user)
    page.locator('[name=password]').fill(os.environ[user.upper() + "_PASSWORD"])
    page.locator('#login button').click()
    expect(page.locator('#dashboard')).to_be_visible()


# ブラウザで社員の申請から運用担当者の完了操作までを通して確認する。
def check(page):
    page.goto('http://127.0.0.1:8080/')
    sign_in(page, 'employee')
    expect(page.locator('#reload')).to_be_enabled()
    # タグのような文字列も入力したとおりに表示されるか、毎回異なる件名で確かめる。
    title = '検証 <b>表示</b> ' + uuid.uuid4().hex
    page.locator('#create').click()
    page.locator('[name=title]').fill(title)
    page.locator('[name=details]').fill('容量拡張 20 → 40 GiB')
    page.locator('#ticket button').click()
    expect(page.locator('#detail h2')).to_have_text(title)
    page.locator('#dismiss').click()
    page.locator('#logout').click()
    # 担当者に切り替えて同じ依頼を検索し、操作後に 3 件の履歴が残るか確認する。
    sign_in(page, 'operator')
    expect(page.locator('#create')).to_be_hidden()
    page.locator('#query').fill(title)
    page.get_by_text(title, exact=True).click()
    page.get_by_text('対応を開始', exact=True).click()
    page.get_by_text('対応を完了', exact=True).click()
    expect(page.locator('.timeline li')).to_have_count(3)
    expect(page.locator('#detail .badge')).to_have_text('完了')
    page.locator('#dismiss').click()
    page.locator('[data-filter=DONE]').click()
    expect(page.locator('#rows tr')).to_have_count(1)
    assert page.evaluate('document.documentElement.scrollWidth <= innerWidth')


def preview(page):
    # CI の一時 DB に架空の依頼を登録する。保存する画面に実際の依頼内容を含めない。
    def post(path, body, token=None):
        headers = {"Content-Type": "application/json"}
        if token:
            headers["Authorization"] = "Bearer " + token
        method = "PATCH" if path.endswith("/status") else "POST"
        req = Request("http://127.0.0.1:8080/api/" + path, data=json.dumps(body).encode(),
                      method=method, headers=headers)
        with urlopen(req, timeout=10) as result:
            return json.load(result)

    tokens = [post("auth/login", {"username": user, "password": os.environ[user.upper() + "_PASSWORD"]})["token"]
              for user in ("employee", "operator")]
    demo = [
        ("監視用ロールの権限見直し", "IAM", "STG", 2),
        ("データベース検証用サーバーの追加", "EC2", "DEV", 1),
        ("ストレージのスナップショット取得", "EBS", "PROD", 2),
        ("検証環境のサブネット追加", "NETWORK", "DEV", 0),
        ("バッチ処理用インスタンスの作成", "EC2", "STG", 2),
        ("開発チームへの参照権限の付与", "IAM", "DEV", 0),
        ("社内 VPN からの接続許可", "NETWORK", "PROD", 1),
        ("検証サーバーの EBS 容量拡張", "EBS", "DEV", 0),
    ]
    for title, category, env, count in demo:
        ticket = post("tickets", dict(title=title, category=category, environment=env, details="検証用"), tokens[0])
        for status in ["WORKING", "DONE"][:count]:
            post(f"tickets/{ticket['ticket']['id']}/status", {"status": status}, tokens[1])

    page.goto("http://127.0.0.1:8080/")
    sign_in(page, "employee")
    expect(page.locator("#rows tr")).to_have_count(8)
    page.screenshot(path="portal.png", full_page=True)


if __name__ == '__main__':
    with sync_playwright() as p:
        chrome = shutil.which('google-chrome') or shutil.which('chromium')
        browser = p.chromium.launch(executable_path=chrome)
        # PC とスマートフォンの画面幅で同じ操作を試し、横にはみ出さないかも確認する。
        for width in (1366, 390):
            page = browser.new_page(viewport={'width': width, 'height': 900})
            check(page)
            page.close()
        if os.getenv("CI") == "true":
            preview(browser.new_page(viewport={"width": 1344, "height": 900}))
        browser.close()
