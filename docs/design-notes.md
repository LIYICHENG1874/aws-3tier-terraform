# AWS 構成を考えたときのメモ

[README](../README.md) · [Terraform の入口](../main.tf) · [旧構成図](legacy/architecture.png)

## 静的ページから申請画面に変えると何が違うか

以前のサンプルでは、Apache のページが表示されれば動作を確認できました。OpsDesk では画面が開いても、DB に接続できなければ依頼を登録できません。そこで、画面の表示とデータの保存を分けて確認することにしました。

| 確認する箇所 | Terraform での設定 |
|---|---|
| 画面の取得 | [CloudFront](../modules/edge/main.tf) から S3 の静的ファイルを取得。S3 の直接公開は無効 |
| 申請の送信 | `/api/*` は VPC オリジン経由で[内部 ALB](../modules/application/main.tf) に送り、EC2 の 8080 番ポートに転送 |
| 依頼の保存 | EC2 から [RDS](../modules/database/main.tf) に TCP 3306 で接続。DB 用サブネットにはインターネット向けのルートを設定しない |

ブラウザから CloudFront までは HTTPS、CloudFront から ALB、ALB から EC2 までは HTTP、EC2 から RDS までは TLS を使う想定です。CloudFront の入口は公開されるため、検証には架空のデータだけを使います。

## サブネットと外部通信

[README の表](../README.md#サブネットの構成)は [Terraform の既定値](../variables.tf)を使った例です。[main.tf](../main.tf) で利用可能な標準 AZ を名前順に並べ、先頭の 2 つを AZ 1、AZ 2 としています。

[ルートテーブル](../modules/network/main.tf)は用途別に 3 つ用意し、同じ用途のサブネットで共有します。EC2 と DB 初期化用 Lambda が Secrets Manager に接続するときは、どちらの AZ からも `public-a` の NAT Gateway を経由し、Internet Gateway に出ます。CloudFront から内部 ALB へのリクエストは NAT Gateway を通りません。

DB 用サブネットにはデフォルトルートがなくても、VPC 内のローカルルートで EC2 と Lambda から RDS に接続できます。

## どこまで正常なら「動いている」と言えるか

ALB のヘルスチェックでは、[`/api/health`](../backend/src/main/java/jp/opsdesk/Accounts.java) で Java アプリが応答するかだけを確認します。ここで共有 DB への接続まで確認すると、DB に障害が起きたときに全台が異常と判定され、EC2 の交換を繰り返すおそれがあるためです。

一方、利用者が依頼を出せるかは、ログイン、登録、再取得まで試さないと分かりません。[API テスト](../scripts/smoke.py)でこの流れを確認できます。[EC2 の入れ替え試験](lab.md#検証結果)では、交換中の HTTP 応答と交換前後の依頼の読み出しを分けて確認しました。ALB が返した 5xx は、現在の[アプリ用アラーム](../modules/monitoring/main.tf)の対象外です。

## セキュリティグループの定義をまとめた理由

矢印は接続を開始する向き、括弧内は [security.tf](../modules/network/security.tf) のセキュリティグループのキーです。

```mermaid
flowchart LR
  CF["CloudFront"] -->|TCP 80| ALB["内部 ALB（alb）"]
  ALB -->|TCP 8080| App["EC2（app）"]
  App -->|TCP 3306| DB["RDS（db）"]
  Init["初期化用 Lambda（init）"] -->|TCP 3306| DB
```

ALB の受信ルールでは、送信元に CloudFront のマネージドプレフィックスリストを指定します。RDS の 3306 番ポートへの接続は、アプリ用の `app` と DB 初期化用の `init` からのみ許可します。

以前の構成では、EC2 から RDS への送信ルールが不足していました。片方だけの設定漏れを防ぐため、1 つの定義から両方のルールを作る形に変更しました。

## 旧構成から変更するときの注意

旧構成と今回の Terraform ではリソースの管理方法が異なります。実際に試す場合は旧環境の state を流用せず、[検証用の手順](lab.md)を確認してください。
