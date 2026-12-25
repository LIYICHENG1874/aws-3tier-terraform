# OpsDesk ｜ 社内向けインフラ作業依頼システムの AWS 移行検証

**移行前に受け付けた依頼を、移行後も同じ番号で開き、誰がいつ対応したかを確認できるか。** 既存システムの AWS 移行を想定し、この問いを検証する個人プロジェクトです。

複数拠点の社員が EBS の拡張や接続許可を申請し、運用担当者が対応状況を更新します。業務フローを維持したまま、1 台のサーバーに同居していたアプリと DB を分離する想定です。移行元は Docker Compose で再現し、移行先は Terraform で定義しました。検証用アプリは申請を記録するだけで、AWS リソースは変更しません。

[要件と設計判断](docs/requirements.md) · [移行と切り戻し](docs/migration.md) · [東京リージョンの費用試算](docs/cost.md) · [PR のテスト結果](https://github.com/LIYICHENG1874/aws-3tier-terraform/pull/1/checks)

| 検証項目 | 移行前の想定 | 移行先の設計と確認方法 |
|---|---|---|
| データの引き継ぎ | 同一ホスト上の MySQL | RDS for MySQL を想定。ローカルでは別の MySQL に 3 表を移し、全行・全列と参照関係を照合 |
| アプリの復旧 | 1 台の故障で受付が停止 | ALB と Auto Scaling で EC2 を交換し、同じ依頼を再取得する[試験を計画](docs/lab.md) |
| 配布と更新 | サーバーごとに手動で反映 | S3 に保存した JAR の SHA-256 を起動時に照合し、起動テンプレートの版を指定してローリング更新 |
| 障害の検知 | 利用者からの連絡に依存 | 正常なターゲット数と 5xx を CloudWatch で監視。DB への読み書きは API テストで別途確認 |

> **検証範囲**　PR では MySQL コンテナ間のデータ移行を実行し、Terraform はモックで検証します。AWS へのデプロイ、RDS への移行、復旧時間の計測は未実施です。

[GitHub Actions の実行記録](https://github.com/LIYICHENG1874/aws-3tier-terraform/actions/runs/51713997048/job/159864567241)では、ユーザー 2 件・依頼 1 件・履歴 3 件が一致し、移行後に依頼 ID 1 を再取得し、新規の依頼 ID 2 を完了しました。

## 移行先の AWS 構成

```mermaid
flowchart TD
  Browser["ブラウザ"] -->|HTTPS| CF["CloudFront"]
  CF -->|OAC| Web["S3 静的サイト"]
  CF -->|"/api/* ・ VPC Origin"| ALB
  subgraph VPC["VPC ・ 東京リージョン ・ 2 AZ"]
    ALB["内部 ALB"] -->|8080| ASG["EC2 Auto Scaling ・ Spring Boot"]
    ASG -->|3306 TLS| DB["隔離サブネット ・ RDS MySQL"]
    Init["DB 初期化 Lambda"] -->|3306 TLS| DB
    ASG -->|外向き通信| NAT["NAT Gateway"]
    Init --> NAT
  end
  NAT --> Secrets["Secrets Manager"]
  NAT --> Assets["S3 バージョン別 JAR"]
  ASG -.-> CW["CloudWatch Logs"]
  ALB -.-> Alarm["CloudWatch Alarms"]
  Alarm --> SNS["SNS"]
```

- CloudFront の標準ドメインで HTTPS を終端し、CloudFront から ALB、ALB から EC2 までは HTTP、EC2 から RDS までは TLS を使用します。API はキャッシュせず、認証ヘッダーを転送します。内部 ALB と EC2 はプライベートサブネットに配置します。
- デフォルトは EC2 1 台です。2 台での切り替え試験も選べます。NAT は 1 台、RDS は Single-AZ で、システム全体の AZ 障害耐性は検証範囲外です。
- 検証用 RDS の自動バックアップは無効です。本番化の前提と復旧目標は[要件](docs/requirements.md)にまとめています。

## 移行を手元で検証する

Python 3 と Docker Compose v2.24.4 以降を使います。AWS 認証情報、既存の `.env`、ホスト側の MySQL は不要です。

```sh
python3 scripts/migration_test.py
```

Windows では `py scripts/migration_test.py` でも実行できます。初回はイメージの取得と Java のビルドに時間がかかります。

1. 使い捨ての環境で社員が 1 件を申請し、運用担当者が完了まで進めます。
2. API を停止し、データだけを空の移行先へ取り込みます。ユーザー、依頼、履歴を照合します。
3. 移行元 DB を停止し、移行先で旧 ID と履歴 3 件を読み出します。新しい依頼も 1 件完了できれば `PASS migration` が表示されます。

[移行テスト](scripts/migration_test.py)は専用の Compose プロジェクトを作り、終了時にそのコンテナとボリュームを削除します。通常の開発環境とは別に実行できます。

## 画面を手元で試す

移行テストとは独立した通常の開発環境です。リポジトリのルートで実行します。すでに `.env` がある場合は 2 行目から始めます。

```sh
python3 scripts/local_env.py
docker compose up --build
```

Windows では `python3` の代わりに `py` も利用できます。[ローカル画面](http://127.0.0.1:8080/)を開き、生成された `.env` のパスワードを使います。ローカルでは Spring Boot が画面と API の両方を配信します。

1. `employee` と `EMPLOYEE_PASSWORD` でログインし、開発サーバーのディスク拡張を申請します。
2. ログアウト後、`operator` と `OPERATOR_PASSWORD` でログインします。依頼を開いて「対応を開始」「対応を完了」の順に操作します。
3. `employee` で再度ログインし、同じ番号の依頼に 3 件の履歴が残っていることを確認します。

![CI の検証用データを表示した作業依頼一覧](docs/portal.png)

終了時は `docker compose down` でデータを保持できます。初回に作成したアカウントのパスワードは DB にハッシュで保存されます。既存の DB を使う場合、同じ `.env` を手元に保管してください。

## 検証の入り口

| 内容 | ファイル |
|---|---|
| 通信制御 | [セキュリティグループ](modules/network/security.tf) · [送受信ルールのテスト](modules/network/tests/traffic.tftest.hcl) |
| 権限・状態遷移・二重更新 | [API テスト](scripts/smoke.py) · [設計の変更点](docs/design-notes.md) |
| AWS での手動デプロイ | [構成](main.tf) · [OIDC を使うワークフロー](.github/workflows/lab.yml) · [起動・検証・削除の手順](docs/lab.md) |
| PR 検証と画面テスト | [Check](.github/workflows/check.yml) · [Playwright](scripts/browser_test.py) |
| ネットワーク、データ、アプリ、配信、監視 | [5 つの Terraform モジュール](modules) |
| アプリの起動とログ収集 | [EC2 起動スクリプト](modules/application/boot.sh.tftpl) |
| API とデータモデル | [Java 17 / Spring Boot](backend/src/main/java/jp/opsdesk) · [MySQL 8.4](database/schema.sql) |

[旧構成](https://github.com/LIYICHENG1874/aws-3tier-terraform/tree/1b0d964e1dff0093ac1a39bbbfbf63dcdfd6610e)と[別環境の疎通検証](https://github.com/LIYICHENG1874/ec2-backend-verification)をもとに、検証用アプリを新たに実装しました。旧環境の state と互換性はありません。
