# OpsDesk｜Terraform で学ぶ AWS の 3 層構成

普段は AWS の運用業務で、EC2 のディスク拡張やセキュリティグループの変更に携わっています。設計・構築の基礎を学ぶため、身近な作業依頼を題材に、Web アプリの 3 層構成を Terraform で定義しました。

たとえば、社員が「開発サーバーの EBS を 20 GiB から 40 GiB に拡張したい」と申請し、運用担当者が対応状況を更新します。OpsDesk で扱うのは依頼と履歴で、実際の EBS 容量は変わりません。

## 画面を開いてから依頼を保存するまで

![OpsDesk の AWS 構成図。CloudFront が静的ファイルを S3 から取得し、申請 API を内部 ALB に転送。2 つの AZ にまたがる構成で、EC2 は 1 台、RDS for MySQL は Single-AZ。](docs/architecture.drawio.svg)

### サブネットの構成

| 用途 | 配置するもの | AZ 1 | AZ 2 | デフォルトルート |
|---|---|---|---|---|
| Public | NAT Gateway（AZ 1 のみ） | 10.0.1.0/24 | 10.0.2.0/24 | Internet Gateway |
| Private | ALB、EC2 | 10.0.11.0/24 | 10.0.12.0/24 | NAT Gateway |
| DB | RDS（1 台） | 10.0.21.0/24 | 10.0.22.0/24 | なし |

申請と履歴は RDS に保存するため、EC2 を入れ替えてもデータは残る構成です。ALB、EC2、RDS の間は[必要なポートだけ](modules/network/security.tf)を許可しています。各モジュールは [main.tf](main.tf) からたどれます。

## EC2 の交換中に API は応答するか

Terraform で東京リージョンに検証環境を構築し、各構成で 1 回ずつ試験を行いました。試験後に検証環境を削除しました。

各構成で EC2 を 1 台だけ手動で `Unhealthy` に設定し、Auto Scaling による交換中も CloudFront 経由で `/api/health` を約 5 秒おきに確認しました。

1 台構成では 15 回続けてエラーが返り、最初の失敗から次の正常応答まで **78 秒**かかりました。異なる AZ に 1 台ずつ配置した場合は、交換中も残りの 1 台が応答し、56 回の確認ですべて HTTP 200 が返りました。

![EC2 交換時の HTTP 応答](docs/images/availability-comparison.png)

どちらの構成でも、交換後に同じ依頼と履歴 3 件を読み出せました。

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

[アプリの仕様](docs/requirements.md) · [AWS での検証手順と注意点](docs/lab.md)

## 生成 AI の利用

構成の検討、コードの作成、ドキュメントの整理に生成 AI を利用しています。各設定の目的を調べながら、ローカル環境や自動テストで動作を確認しています。
