# 個人検証で気になった費用

[README](../README.md) · [AWS での後片付け](lab.md#費用と後片付け)

小さな EC2 を 1 台に絞っても、ほかのサービスにはいくらかかるのか。プライベートサブネットから外部へ接続するために用意した NAT Gateway と、EC2 の時間料金を比べました。

## 東京リージョンで 1 か月残した場合の例

2026 年 12 月 25 日の試算例です。オンデマンドで 730 時間、税・割引・無料枠を含めずに計算しています。表の金額はこの 2 項目に限った概算です。

| 項目 | 計算例 | 目安 |
|---|---:|---:|
| [EC2](../modules/application/main.tf)（Linux、`t3.micro`） | 0.0136 USD × 730 時間 | 約 10 USD |
| [NAT Gateway](../modules/network/main.tf)（1 台） | 0.062 USD × 730 時間 | 約 45 USD |

この例では NAT Gateway の時間料金が EC2 の 4 倍以上になります。ほかにも内部 ALB、RDS、ストレージ、パブリック IPv4、通信量などの費用がかかります。

## 費用と可用性のトレードオフ

検証では NAT Gateway を AZ 1 に 1 台だけ置き、時間料金を抑えます。AZ 2 からの通信には AZ 間の転送料金がかかる場合があり、AZ 1 が停止すると AZ 2 からもこの経路で外部に接続できません。各 AZ で独立した外部接続が必要な場合は、AZ ごとに NAT Gateway とプライベート用ルートテーブルを用意します。

EC2 の希望台数は既定で 1 台、RDS は Single-AZ です。サブネットは 2 つの AZ に用意していますが、この設定ではアプリと DB は冗長化されていません。

## 検証の進め方

申請や履歴の確認、[DB の入れ替え](migration.md) は Docker で繰り返せます。[EC2 の入れ替え試験](lab.md#検証結果)では、同じ環境で EC2 を 1 台から 2 台に増やし、試験後に両方とも削除しました。EC2 を止めても NAT Gateway などは残るので、終了後は削除対象と残ったリソースを確認します。

参考にした単価は [EC2](https://dev.classmethod.jp/en/articles/ec2-t8i-tokyo-launch/) と [NAT Gateway](https://www.issoh.co.jp/column/details/3105/) の東京リージョンの例です。実行前に [AWS Pricing Calculator](https://calculator.aws/) で利用時間に合わせて再計算します。
