# OpsDesk｜AWS 3層構成の設計・構築

普段は AWS の運用業務で、EC2 のディスク拡張やセキュリティグループの変更に携わっています。設計・構築の経験を積むため、身近な作業依頼を題材に、Terraform を使って AWS 上に 3 層構成の Web アプリケーションを構築しました。

たとえば、社員が「開発サーバーの EBS を 20 GiB から 40 GiB に拡張したい」と申請し、運用担当者が対応状況を更新します。OpsDesk で扱うのは依頼と履歴で、実際の EBS 容量は変わりません。

## AWS 構成図

![OpsDesk の AWS 構成図。CloudFront が静的ファイルを S3 から取得し、申請 API を内部 ALB に転送。2 つの AZ にまたがる構成で、EC2 は 1 台、RDS for MySQL は Single-AZ。](docs/architecture.drawio.svg)

### サブネットの構成

| 用途 | 配置するもの | AZ 1 | AZ 2 | デフォルトルート |
|---|---|---|---|---|
| Public | NAT Gateway（AZ 1 のみ） | 10.0.1.0/24 | 10.0.2.0/24 | Internet Gateway |
| Private | ALB、EC2 | 10.0.11.0/24 | 10.0.12.0/24 | NAT Gateway |
| DB | RDS（1 台） | 10.0.21.0/24 | 10.0.22.0/24 | なし |

申請と履歴は RDS に保存するため、EC2 を入れ替えてもデータは残る構成です。ALB、EC2、RDS の間は[必要なポートだけ](modules/network/security.tf)を許可しています。

## AWS 環境での動作確認

東京リージョンに検証環境を構築し、CloudFront 経由でログインから作業依頼の登録、ステータス変更、履歴の参照まで確認しました。

また、EC2 の 1 台構成と 2 台構成でインスタンスの入れ替え試験を行い、入れ替え中の API の応答と、入れ替え後のデータの保持を確認しました。

## 関連ドキュメント

- [設計方針](docs/design-notes.md)
- [AWS での検証手順・結果](docs/lab.md)
- [コスト試算](docs/cost.md)
