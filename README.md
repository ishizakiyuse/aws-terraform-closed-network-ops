# Terraform による閉域網 AWS 基盤構築と障害自動検知・復旧実践

## 1. プロジェクト概要

本番環境のセキュリティ要件を想定し、インターネットゲートウェイ（IGW）やパブリックIPを持たない**完全閉域網のAWSインフラ基盤**を Terraform でコード化（IaC）しました。  
また、構築後の運用保守を見据え、VPCエンドポイント経由での安全なサーバーログイン（Session Manager）と、ログ調査による障害の原因特定・設定修正までの一連の運用フローを検証しています。

## 2. システム構成図

```mermaid
flowchart LR
    Admin["運用担当者<br>(AWS Console / CloudShell)"] -->|IAM認証 / 内部経路| VPCE["VPCエンドポイント<br>(SSM / EC2Messages / SSMMessages)"]
    subgraph VPC ["VPC (完全閉域網 / IGWなし)"]
        subgraph Subnet ["プライベートサブネット"]
            VPCE -->|Session Manager接続| EC2["Amazon EC2<br>(Amazon Linux 2023)<br>パブリックIPなし"]
        end
    end
    EC2 -->|認証情報取得| SM["AWS Secrets Manager<br>(DBパスワード分離管理)"]
```

## 3. 使用技術・AWSサービス一覧

| カテゴリ | サービス / 技術 | 用途・設計意図 |
| :--- | :--- | :--- |
| **ネットワーク** | Amazon VPC / Private Subnet | インターネットゲートウェイ（IGW）を廃止した完全閉域網の構築 |
| **セキュリティ・接続** | VPC Endpoint / AWS Systems Manager | 踏み台サーバーやSSH（22番ポート）を使わない安全な閉域ログイン |
| **コンピュート** | Amazon EC2 (Amazon Linux 2023) | パブリックIPを付与しないアプリケーション・バッチ実行基盤 |
| **秘匿情報管理** | AWS Secrets Manager | DB接続パスワード等をコード内にハードコーディングせず安全に分離 |
| **IaC（自動化）** | Terraform (`init` / `plan` / `apply` / `destroy`) | VPC・セキュリティグループ・VPCエンドポイント・EC2（計13リソース）の一括構築・削除 |

## 4. 工夫したポイント（実務視点の設計意図）

1. **完全閉域網（ゼロトラスト）のネットワーク設計**
   * 外部からの不正アクセス経路を物理的に遮断するため、インターネットゲートウェイ（IGW）を設置せず、EC2インスタンスにもパブリックIPを一切付与しないプライベートサブネット構成としました。
2. **VPCエンドポイント経由でのセキュアな運用保守経路の確保**
   * 閉域網内のサーバーへ安全にログインするため、3種類のSSM関連VPCエンドポイントを構築し、インターネットを経由せずAWS内部ネットワークのみで `Session Manager` 接続できる環境を実装しました。
3. **秘匿情報（シークレット）のコード分離管理**
   * セキュリティリスクとなる認証情報の平文管理を防ぐため、`AWS Secrets Manager` を用いてDBパスワード等をTerraformコードから分離して安全に管理する構成としました。

## 5. 動作確認・障害復旧エビデンス

### 1. Terraform によるリソース一括作成
`terraform apply` を実行し、VPC・セキュリティグループ・VPCエンドポイント・EC2など計13リソースをコードから自動構築しました。

<img width="1509" height="735" alt="FireShot Capture 718 - CloudShell - New Project_ -  562984408789-qirshxud ap-northeast-1 console aws amazon com" src="https://github.com/user-attachments/assets/3931e760-bcc9-4963-821b-2ed7121804f5" />


### 2. 閉域網（パブリックIPなし）の確認
EC2のコンソール画面から、`prod-closed-app-server` にパブリックIPv4アドレスが割り当てられていないことを確認しました。

<img width="1509" height="735" alt="FireShot Capture 719 - インスタンス - EC2 - New Project_ -  562984408789-qirshxud ap-northeast-1 console aws amazon com" src="https://github.com/user-attachments/assets/14925377-aafa-497f-8e06-d53b0db64586" />


### 3. ログ調査と設定修正による障害復旧
`Session Manager` でサーバーへログインし、エラーを出していたバッチ処理の原因調査から復旧までを実施しました。
1. **ログ確認**: `tail -n 5 /var/log/app/batch.log` でDB接続のタイムアウトエラーを検知。
2. **原因特定**: `cat /opt/app/config.env` を確認し、ポート番号が `DB_PORT=3306_INVALID` に設定されていることを特定。
3. **設定修正**: `sudo sed -i 's/3306_INVALID/3306/g' /opt/app/config.env` で設定ファイルを修正し、正常稼働へ復旧。

<img width="1509" height="735" alt="FireShot Capture 720 - i-016d060c1aaf0c114 session - Session Manager - システムマネージャー - New Pr_ -  562984408789-qirshxud ap-northeast-1 console aws amazon com" src="https://github.com/user-attachments/assets/12651d93-3966-4c2d-acf8-259c92fec607" />
