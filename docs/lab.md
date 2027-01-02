# AWS での構築と EC2 の入れ替え試験

[README](../README.md) · [検証結果](#検証結果) · [ローカルでの動作確認](requirements.md#ローカルでの動作確認)

> 東京リージョンの個人検証用です。リソースの利用には料金が発生し、削除時には検証用 DB の最終スナップショットを残しません。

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
2. Terraform（今回の検証は 1.14.3、CI は 1.13.5）、AWS CLI v2、Bash、jq を使います。認証は AWS CLI の一時認証情報で行います。**旧構成の作業ディレクトリ、state、tfvars は再利用しないでください。** 検証用の新しいチェックアウトで次を実行します。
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

## 手元からの実行

リポジトリのルートで、上の手順と同じ Bash セッションを使います。JDK 17、Maven、Python 3.10 以上と pip、sha256sum、curl も必要です。AWS の認証には一時認証情報を使い、実行先が検証用アカウントであることを確認します。

```bash
export ACCOUNT="${TF_VAR_account_id:?確認済みのアカウント ID が必要です}"
export CAPACITY=1 EXISTING_DIGEST='' CONFIRMATION='' OPERATION=plan
bash scripts/lab.sh check
mvn -B -ntp -f backend/pom.xml verify
python3 scripts/package_db.py
bash scripts/lab.sh run
```

`check` は入力値だけを確認します。`plan` では作成・変更・削除の対象を確認します。ビルドや計画に失敗した場合はここで止めます。

次のコマンドは料金が発生するリソースを作成します。計画を確認したら、コードと成果物を変更せずに実行します。スクリプトは再度 plan を作成し、その計画を適用してヘルスチェックを行います。

```bash
OPERATION=deploy CONFIRMATION='DEPLOY opsdesk-lab' bash scripts/lab.sh run
```

初期化 Lambda がテーブルとアプリ専用ユーザーを作成します。EC2 はマスターパスワードを取得せず、アプリ用シークレットを起動時に読み取ります。DB スキーマは新規作成向けで、既存テーブルの変更には別途マイグレーションが必要です。JAR のみ戻す場合は旧リリースの SHA-256 を 環境変数 `EXISTING_DIGEST` に指定します。DB、静的画面、Terraform コードは元に戻りません。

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

1. `CAPACITY=1` の状態で依頼 ID とリリースを記録し、以下の交換試験を行います。その後、同じリリースを `CAPACITY=2` で再デプロイし、異なる AZ の 2 台が Healthy になったら同じ試験を繰り返します。
2. 交換前から復旧後まで CloudFront 経由で `/api/health` を呼び、リクエスト開始時刻、HTTP ステータス、所要秒数を記録します。各リクエストの終了後に 5 秒待ちます。操作直前の時刻を別に記録し、検証対象の ASG に属する 1 台を `Unhealthy` に指定します。希望台数を減らさず、ASG のアクティビティ、ALB の HealthyHostCount、新しいインスタンスのログも確認します。この操作はインスタンス交換の試験です。プロセス障害を ALB が検出する試験は別に行います。
3. 上の括弧内の最後の行を `python3 scripts/smoke.py "$base" --verify 依頼ID` に差し替えて実行します。交換の前後で同じ依頼の完了状態と履歴 3 件を確認します。復旧時間とリクエスト失敗数は実測した値のみ記録します。
4. 異常時は CloudWatch Logs の `/opsdesk/opsdesk-lab/app` で、`{instance_id}/boot`（起動ログ）と `{instance_id}/app`（アプリログ）を確認します。CloudWatch Agent の起動前に処理が止まると、ログが届かないことがあります。その場合は EC2 のシステムログも確認します。アラームは SNS トピックに送信します。メール通知が必要な場合は購読の追加と承認が別途必要です。

## 検証結果

2027 年 1 月 2 日、東京リージョンで各構成を 1 回ずつ試しました。各試験で EC2 を 1 台だけ手動で `Unhealthy` に設定し、CloudFront 経由で `/api/health` を約 5 秒おきに確認しました。

1 台構成では 65 回のうち 15 回連続でエラーが返り、最初のエラーから次の HTTP 200 まで 78 秒かかりました。2 台構成では 56 回すべてが HTTP 200 でした。

![EC2 入れ替え時の HTTP 応答](images/availability-comparison.png)

どちらの構成でも、入れ替え後に同じ依頼と履歴 3 件を読み出せました。試験後に検証環境を削除しました。

## 費用と後片付け

検証記録を保存し、削除対象のアカウントと state を確認してから、同じシェルでアプリ環境を削除します。DB のデータも削除されます。

```bash
OPERATION=destroy CONFIRMATION='DESTROY opsdesk-lab' EXISTING_DIGEST='' bash scripts/lab.sh run
```

- NAT Gateway、ALB、EC2、RDS、パブリック IPv4 はアクセスがなくても費用が発生し得ます。ほかにシークレット、ログ、アラーム、ストレージ、転送量などを確認します。料金は [AWS Pricing Calculator](https://calculator.aws/) で東京リージョンと稼働時間を指定して確認します。
- **失敗・中断・タイムアウト時もリソースは残り得ます。** 終了後は `destroy` を実行し、各サービスと state を確認します。実験用 DB は最終スナップショットなし、アプリシークレットは復旧猶予なしで削除します。必要な検証記録は事前に保存します。
- 初回デプロイの途中で失敗した場合も、同じアカウントと state で片付けます。CloudFront や VPC 内のネットワークインターフェイスの削除には時間がかかることがあります。失敗時は残存リソースを確認してから再試行します。
- 別管理の state、過去バージョン、配布済み JARは残ります。再利用しない場合に限り、アプリの削除完了とバックアップを確認し、対象バケットの全バージョン・削除マーカーを含む中身を確認して空にした後、`terraform -chdir=bootstrap destroy` を実行します。
