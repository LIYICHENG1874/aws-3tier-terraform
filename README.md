# OpsDesk｜Terraform で学ぶ AWS の 3 層構成

普段は AWS の運用業務で、EC2 のディスク拡張やセキュリティグループの変更に携わっています。設計・構築の基礎を学ぶため、身近な作業依頼を題材に、Web アプリの 3 層構成を Terraform で定義しました。

たとえば、社員が「開発サーバーの EBS を 20 GiB から 40 GiB に拡張したい」と申請し、運用担当者が対応状況を更新します。OpsDesk で扱うのは依頼と履歴で、実際の EBS 容量は変わりません。

**個人検証の範囲**　アプリの動作は Docker Compose と GitHub Actions で確認し、Terraform はモックでテストしました。AWS 上での構築と疎通確認は未実施です。

## 画面を開いてから依頼を保存するまで

```mermaid
flowchart TD
  Browser["ブラウザ"] -->|HTTPS| CF["CloudFront"]
  CF -->|画面の取得| S3["S3（HTML・CSS・JS）"]
  CF -->|申請 API| ALB["内部 ALB"]
  ALB -->|HTTP 8080| EC2["EC2（Spring Boot）"]
  EC2 -->|MySQL 3306| DB["RDS for MySQL"]
```

画面は S3 から配信し、申請は EC2 上の API で処理します。依頼と履歴は RDS に保存する構成にして、アプリを入れ替えてもデータを引き継げるようにしました。[main.tf](main.tf) から各モジュールをたどれます。

### セキュリティグループを見直した例

[以前の設定](https://github.com/LIYICHENG1874/aws-3tier-terraform/blob/1b0d964e1dff0093ac1a39bbbfbf63dcdfd6610e/security_groups.tf)では、RDS 側で TCP 3306 の受信を許可していましたが、EC2 側で送信できるのは TCP 443 だけでした。これでは EC2 から MySQL に接続できません。

片方の設定漏れを防ぐため、[通信元・宛先・ポート](modules/network/security.tf)を 1 か所にまとめ、同じ定義から送信と受信のルールを作るようにしました。[Terraform のテスト](modules/network/tests/traffic.tftest.hcl)で両方の設定を確認できます。

## 実際に試したこと

| 確かめたいこと | 確認方法と結果 |
|---|---|
| 状態を変更できるのは運用担当者だけか | [API テスト](scripts/smoke.py)で、社員による状態変更は拒否され、運用担当者は対応を進められることを確認 |
| アプリを再起動しても履歴は残るか | [CI](.github/workflows/check.yml) で Java を再起動し、同じ依頼番号で完了状態と履歴 3 件を再取得 |
| DB を入れ替えても読み書きできるか | [追加の検証](docs/migration.md)で、移行元の MySQL を停止した後も、移行先で以前の依頼を開き、新規の依頼を登録・完了 |

[GitHub Actions の結果](https://github.com/LIYICHENG1874/aws-3tier-terraform/pull/1/checks) · [構成を考えたときのメモ](docs/design-notes.md) · [費用のメモ](docs/cost.md)

## 手元で試す

Python 3 と Docker Compose を使います。Windows では `python3` の代わりに `py` でも実行できます。`.env` がすでにある場合は 2 行目から始めます。

```sh
python3 scripts/local_env.py
docker compose up --build -d
```

起動後に [ローカル画面](http://127.0.0.1:8080/) を開きます。手元では Spring Boot が画面と API の両方を提供し、データは別の MySQL コンテナに保存します。

1. `employee` でログインし、作業を申請して依頼番号を控えます。パスワードは `.env` の `EMPLOYEE_PASSWORD` です。
2. ログアウトし、`operator` と `OPERATOR_PASSWORD` でログインします。同じ依頼を開き「対応を開始」「対応を完了」の順に押します。
3. `docker compose restart api` でアプリだけを再起動します。起動後に画面を再読み込みし、社員としてログインし直して、同じ番号で検索すると、申請・対応中・完了の 3 件が履歴に残っています。

![OpsDesk の作業依頼一覧（テストデータ）](docs/portal.png)

終了時は `docker compose down` を実行します。次回も同じデータを使う場合は、DB のボリュームと `.env` を残してください。

## 次に試したいこと

AWS で EC2 を交換した後も、同じ依頼を読み出せるかを確認したいです。EC2 が 1 台の場合と 2 台の場合で、交換中に依頼を開けない時間がどれくらい変わるかも比較する予定です。

[アプリの仕様](docs/requirements.md) · [AWS での検証手順案と注意点](docs/lab.md)

## 生成 AI の利用

構成の検討、コードの作成、ドキュメントの整理に生成 AI を利用しています。各設定の目的を調べながら、ローカル環境や自動テストで動作を確認しています。
