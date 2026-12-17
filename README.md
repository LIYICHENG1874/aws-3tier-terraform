# OpsDesk ｜ AWS 上の社内向けインフラ作業依頼システム

社員が EBS の拡張や接続許可を申請し、運用担当者が対応状況を更新する検証用アプリです。**EC2 を入れ替えても同じ依頼を追跡できるか**をテーマに、Terraform でネットワーク、アプリの配布、データの永続化、監視を設計しました。このアプリは依頼の記録と進捗管理のみを行い、AWS リソースは変更しません。

[PR のテスト結果](https://github.com/LIYICHENG1874/aws-3tier-terraform/pull/1/checks) · [Terraform 構成](main.tf) · [設計の変更点](docs/design-notes.md) · [AWS での検証と削除](docs/lab.md)

| 項目 | 実装と確認方法 |
|---|---|
| 通信制御 | [SG 間の通信](modules/network/security.tf)を送信・受信の両側に展開。MySQL の送信許可漏れを [Terraform テスト](modules/network/tests/traffic.tftest.hcl)で検出 |
| デプロイ | [GitHub Actions](.github/workflows/lab.yml) から OIDC で認証。JAR の SHA-256 を起動時に照合し、起動テンプレートの版を指定してローリング更新 |
| 障害対応 | ALB のヘルスチェックを ASG に連携。CloudWatch にインスタンス別のログを集約し、正常台数の不足や 5xx を検知 |
| データ整合性 | 状態変更と履歴を同じトランザクションで保存。権限違反、順序違反、二重更新、アプリ再起動後の読み出しを [API テスト](scripts/smoke.py)で確認 |

## 構成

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

- CloudFront の標準ドメインで HTTPS を終端し、VPC 内は HTTP を使用します。API はキャッシュせず、認証ヘッダーを転送します。内部 ALB と EC2 はプライベートサブネットに配置します。
- デフォルトは EC2 1 台です。2 台での切り替え試験も選べます。NAT は 1 台、RDS は Single-AZ で、システム全体の AZ 障害耐性は検証範囲外です。
- PR では AWS の認証情報を使いません。Terraform はモックで検証します。**実際の AWS 環境での構築、復旧時間、障害中のリクエスト成功率は未検証**です。

## 手元で試す

Python 3 と Docker Compose v2 を使い、リポジトリのルートで次を実行します。AWS アカウントは不要です。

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
| PR 検証と画面テスト | [Check](.github/workflows/check.yml) · [Playwright](scripts/browser_test.py) |
| ネットワーク、データ、アプリ、配信、監視 | [5 つの Terraform モジュール](modules) |
| アプリの起動とログ収集 | [EC2 起動スクリプト](modules/application/boot.sh.tftpl) |
| API とデータモデル | [Java 17 / Spring Boot](backend/src/main/java/jp/opsdesk) · [MySQL 8.4](database/schema.sql) |

[旧構成](https://github.com/LIYICHENG1874/aws-3tier-terraform/tree/1b0d964e1dff0093ac1a39bbbfbf63dcdfd6610e)と[別環境の疎通検証](https://github.com/LIYICHENG1874/ec2-backend-verification)をもとに、検証用アプリを新たに実装しました。旧環境の state と互換性はありません。
