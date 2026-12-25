# 東京リージョンの費用試算

[概要](../README.md) · [要件](requirements.md) · [検証環境の削除手順](lab.md#費用と後片付け)

既定の構成を 730 時間維持すると、**下表の主要項目で月額約 99.35 USD**。このうち NAT Gateway とパブリック IPv4 の時間料金が 48.91 USD を占める。移行データの照合はローカルで繰り返し、AWS は VPC 内の疎通や EC2 の交換を試す時間に限って利用する方針とした。

## 計算の前提

2026 年 12 月 25 日時点の試算例。東京（`ap-northeast-1`）、Linux、オンデマンド、税別。無料利用枠、クレジット、長期割引を適用せず、更新時の一時的な増台は含めない。金額は USD で、小計は丸める前の値から計算した。

| 課金項目 | 数量 × 参考単価 | 月額 |
|---|---:|---:|
| [NAT Gateway](../modules/network/main.tf) | 1 台 × 730 h × 0.062 | 45.26 |
| パブリック IPv4（NAT の EIP） | 1 個 × 730 h × 0.005 | 3.65 |
| [内部 ALB](../modules/application/main.tf) | 1 台 × 730 h × 0.0243 | 17.74 |
| EC2 `t3.micro` | 1 台 × 730 h × 0.0136 | 9.93 |
| EBS gp3 | 10 GB × 0.096 | 0.96 |
| [RDS for MySQL](../modules/database/main.tf) `db.t4g.micro` Single-AZ | 1 台 × 730 h × 0.025 | 18.25 |
| RDS 汎用 SSD | 20 GB × 0.138 | 2.76 |
| Secrets Manager（DB 管理用とアプリ用） | 2 個 × 0.40 | 0.80 |
| **主要項目の小計** | | **99.35** |

RDS の `storage_type` は Terraform で明示していないため、ここでは汎用 SSD の試算単価を置いた。適用前に plan の実際のストレージ種別と料金を再確認する。

## 台数を増やすと何が変わるか

| 運用案 | 主要項目の月額 | 判断材料 |
|---|---:|---|
| ローカル移行試験のみ | AWS 利用料 0 | データ照合と API の確認が目的なら、この方法で足りる |
| `capacity=1` | 99.35 | 基本の疎通を確認。EC2 交換中は受付が止まり得る |
| `capacity=2` | 110.24 | EC2 と EBS を 1 組追加。片方の交換中にもう一方が応答できるかを試す |
| 2 台構成に AZ ごとの NAT と RDS Multi-AZ を追加する案 | 180.16 | NAT と EIP を 1 組追加し、DB とストレージを 2 倍で概算。別途 Terraform の変更と障害試験が必要 |

実際には ALB の LCU、NAT の処理量、AZ 間通信、CloudFront、S3、ログ、アラーム、SNS、Lambda、シークレットの API 呼び出し、CPU クレジット超過、バックアップなども確認する。上の小計は請求額の上限ではない。検証後はアプリ用リソースの削除を確認し、別管理の state、JAR の世代、残存ストレージも点検する。

## 単価の確認先

実行前に [AWS Pricing Calculator](https://calculator.aws/) でリージョン、稼働時間、データ量を指定して再計算する。

| 項目 | AWS 公式 | 東京の参考単価 |
|---|---|---|
| ネットワーク | [VPC・IPv4](https://aws.amazon.com/vpc/pricing/) · [ELB](https://aws.amazon.com/elasticloadbalancing/pricing/) | [NAT](https://www.issoh.co.jp/column/details/3105/) · [ALB](https://www.issoh.co.jp/tech/details/18499/) |
| アプリ | [EC2](https://aws.amazon.com/ec2/pricing/on-demand/) · [EBS](https://aws.amazon.com/ebs/pricing/) | [EC2 単価比較](https://dev.classmethod.jp/en/articles/ec2-t8i-tokyo-launch/) · [AWS Black Belt の EBS 料金表](https://pages.awscloud.com/rs/112-TZM-766/images/AWS-Black-Belt_2024_Amazon-Elastic-Block-Store-Basic_1209_v1.pdf#page=26) |
| DB・認証情報 | [RDS for MySQL](https://aws.amazon.com/rds/mysql/pricing/) · [Secrets Manager](https://aws.amazon.com/secrets-manager/pricing/) | [RDS 単価表](https://www.issoh.co.jp/tech/details/17883/) |
