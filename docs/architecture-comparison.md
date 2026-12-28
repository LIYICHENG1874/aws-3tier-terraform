# OpsDesk の AWS 構成図

[A の原図](architecture.drawio.svg) · [B の原図](architecture-b.drawio.svg) · [サブネットとデフォルトルート](../README.md#サブネットの構成)

## A　リクエストの流れ

![A：CloudFront から S3 と内部 ALB に分岐し、申請 API は EC2 を経由して RDS に接続する。](architecture.drawio.svg)

## B　AZ ごとの配置例

![B：ALB、Auto Scaling グループ、DB サブネットグループは両 AZ にまたがる。EC2 と RDS を AZ 1 に置いた例。](architecture-b.drawio.svg)
