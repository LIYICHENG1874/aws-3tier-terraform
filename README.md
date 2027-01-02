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
