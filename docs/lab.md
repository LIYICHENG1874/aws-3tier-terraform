# AWS 上で試したいことと手順メモ（未実施）

ローカルではアプリを再起動して同じ依頼を読み出せました。次は AWS で EC2 を交換したときに、同じ依頼を再取得できるか、利用者への影響がどのくらいあるかを確認したいです。

> 以下は東京リージョンでの検証用にまとめた手順案です。AWS 上での動作は未確認です。リソースを作成すると料金が発生し、削除時に検証用 DB の最終スナップショットは残りません。[手元での動作確認](../README.md)には AWS は不要です。

<details>
<summary>AWS で試す構成の詳細図</summary>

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

EC2 は既定で 1 台、NAT Gateway は 1 台、RDS は Single-AZ です。検証用の [RDS 設定](../modules/database/main.tf) では自動バックアップを無効にしています。

</details>

## 事前準備

1. 個人の検証用 AWS アカウントを使用し、予算アラートを設定します。公開されるのは CloudFront のエンドポイントです。認証は検証用の 2 アカウントに限定し、実在の申請や機密情報は入力しないでください。
2. Terraform 1.13.5、AWS CLI v2、Bash、jq を使います。認証は AWS CLI の一時認証情報で行います。**旧構成の作業ディレクトリ、state、tfvars は再利用しないでください。** 検証用の新しいチェックアウトで次を実行します。
3. `bootstrap` は状態保存用と JAR 配布用の 2 バケットを管理します。表示された AWS アカウントと plan の内容を確認してから適用します。既存のバケットを取り込まないでください。

```bash
export AWS_REGION=ap-northeast-1
export TF_VAR_account_id=$(aws sts get-caller-identity --query Account --output text)
aws sts get-caller-identity
terraform -chdir=bootstrap init -lockfile=readonly
terraform -chdir=bootstrap plan -out=bootstrap.tfplan
terraform -chdir=bootstrap apply bootstrap.tfplan
```

`bootstrap/terraform.tfstate` は手元で安全に保管します。アプリ用の state は S3 の `opsdesk/lab.tfstate` です。S3 バージョニング、暗号化、ネイティブロックを使用します。別の検証環境と共有しないでください。

## GitHub からの手動実行

- 既定ブランチに [lab.yml](../.github/workflows/lab.yml) が入ってから利用できます。対象はこのリポジトリの `main` だけです。
- GitHub Environment `aws-lab` にデプロイブランチ制限を設け、`main` のみ許可します。レビュー担当者がいる場合は承認ルールを設定します。環境変数として `LAB_ACCOUNT_ID` と `LAB_ROLE_ARN` を登録します。
- AWS 側で GitHub の OIDC プロバイダーと専用ロールを用意します。[信頼ポリシー例](../bootstrap/oidc-trust.json.example)の `ACCOUNT_ID` を置換し、[GitHub の説明](https://docs.github.com/en/actions/how-tos/secure-your-work/security-harden-deployments/oidc-in-aws)で `sub` の形式を確認してください。ID を含む形式の場合はリポジトリの実際の値に合わせます。長期アクセスキーは使用しません。
- 信頼ポリシーとは別に権限ポリシーが必要です。対象は上記バケット、VPC、EC2、ELB、Auto Scaling、RDS、CloudFront、静的サイト用 S3、Lambda、Secrets Manager の管理、Logs、CloudWatch、SNS と検証用 IAM ロールです。作成可能なロールと `iam:PassRole` は実行用ロールに絞ります。アプリのパスワード取得権限をデプロイロールに与える必要はありません。初回はサービスリンクロールの作成権限も確認します。
- [AWS lab (manual)](../.github/workflows/lab.yml) を実行します。通常は `capacity=1` を指定し、`digest` は空欄にします。同じ commit の plan を確認してから deploy を実行します。deploy 時には再度 plan を作り、その実行内で保存した計画を適用します。

| operation | confirmation | 動作 |
|---|---|---|
| `plan` | 空欄 | 変更対象と操作の一覧を表示。リソースの作成・適用なし |
| `deploy` | `DEPLOY opsdesk-lab` | JAR を S3 に保存し、AWS 構成の反映とヘルスチェックを実施 |
| `destroy` | `DESTROY opsdesk-lab` | アプリ用 state 配下のリソースを削除。`digest` は空欄 |

初期化 Lambda がテーブルとアプリ専用ユーザーを作成します。EC2 はマスターパスワードを取得せず、アプリ用シークレットを起動時に読み取ります。DB スキーマは新規作成向けで、既存テーブルの変更には別途マイグレーションが必要です。JAR のみ戻す場合は旧リリースの SHA-256 を `digest` に指定します。DB、静的画面、Terraform コードは元に戻りません。

## 疎通確認と復旧テスト

AWS CLI によるシークレット取得は、閲覧権限のある利用者がローカルの非公開端末で行います。コマンドのトレースは無効にしてください。実際に 1 件の検証用依頼を登録・完了します。

```bash
set +x
state=$(terraform -chdir=bootstrap output -raw state_bucket)
terraform init -reconfigure -lockfile=readonly -backend-config="bucket=$state" -backend-config="region=ap-northeast-1"
base=$(terraform output -raw portal_url)
secret=$(terraform output -raw runtime_secret_arn)
(
  values=$(aws secretsmanager get-secret-value --secret-id "$secret" --query SecretString --output text)
  export EMPLOYEE_PASSWORD=$(jq -er .EMPLOYEE_PASSWORD <<<"$values")
  export OPERATOR_PASSWORD=$(jq -er .OPERATOR_PASSWORD <<<"$values")
  python3 scripts/smoke.py "$base"
)
```

1. `capacity=1` の状態で依頼 ID とリリースを記録し、以下の交換試験を行います。その後、同じリリースを `capacity=2` で再デプロイし、異なる AZ の 2 台が Healthy になったら同じ試験を繰り返します。
2. 交換前から復旧後まで一定間隔で同じ依頼の読み出しを試し、時刻と成否を記録します。検証対象の ASG に限り、1 台のインスタンスを異常とマークします。希望台数を減らさず、ASG のアクティビティ、ALB の HealthyHostCount、新しいインスタンスのログも確認します。この操作はインスタンス交換の試験です。プロセス障害を ALB が検出する試験は別に行います。
3. 上の括弧内の最後の行を `python3 scripts/smoke.py "$base" --verify 依頼ID` に差し替えて実行します。旧 ID と履歴 3 件を確認します。復旧時間とリクエスト失敗数は実測した値のみ記録します。
4. 異常時は CloudWatch Logs の `/opsdesk/opsdesk-lab/app` で起動ログとアプリログを確認します。アラームは SNS トピックに送信します。メール通知が必要な場合は購読の追加と承認が別途必要です。

## 費用と後片付け

- NAT Gateway、ALB、EC2、RDS、パブリック IPv4 はアクセスがなくても費用が発生し得ます。ほかにシークレット、ログ、アラーム、ストレージ、転送量などを確認します。料金は [AWS Pricing Calculator](https://calculator.aws/) で東京リージョンと稼働時間を指定して確認します。
- **失敗・中断・タイムアウト時もリソースは残り得ます。** 終了後は `destroy` を実行し、各サービスと state を確認します。実験用 DB は最終スナップショットなし、アプリシークレットは復旧猶予なしで削除します。必要な検証記録は事前に保存します。
- 初回デプロイの途中で失敗した場合も、同じアカウントと state で片付けます。CloudFront や VPC 内のネットワークインターフェイスの削除には時間がかかることがあります。失敗時は残存リソースを確認してから再試行します。
- 別管理の state、過去バージョン、配布済み JAR、ロール、OIDC 設定は残ります。再利用しない場合に限り、アプリの削除完了とバックアップを確認し、対象バケットの全バージョン・削除マーカーを含む中身を確認して空にした後、`terraform -chdir=bootstrap destroy` を実行します。共有の OIDC プロバイダーは削除しないでください。
