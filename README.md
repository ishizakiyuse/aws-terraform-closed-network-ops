# Terraform による閉域網 AWS 基盤構築と障害復旧実践（基礎編）

> **📌 学習の位置づけ（シリーズ第1弾・基礎編）**  
> 本作は「閉域網の構築とSession Manager経由の障害復旧フロー」を習得するための **第1弾（基礎編）** です。本作で残った課題（Secrets Manager用のVPCエンドポイント追加・実測値取得、CloudWatchによる自動検知）は、発展編である **[aws-terraform-closed-network-monitoring](https://github.com)** にて解決・実装しています。

## 1. プロジェクト概要・検証要件

インターネットゲートウェイ（IGW）やパブリックIPを持たない**閉域網のAWSインフラ基盤**を Terraform でコード化（IaC）し、構築後の運用保守を見据えた障害切り分け〜復旧までの基本フローを検証しました。

* **検証の目標・要件**: 外部公開面を排除した最小経路の構築と、手動調査による復旧手順の確認（目標復旧時間：10分以内 / 検証コスト：1時間あたり約10円台に抑制）
* **設計のトレードオフ**: コスト増となる NAT Gateway（約6円/時）は採用せず、構築・接続に必要な VPCエンドポイントのみを配置しました。

## 2. システム構成図

```mermaid
flowchart LR
    Admin["運用担当者<br>(AWS Console / CloudShell)"] -->|IAM認証 / 内部経路| VPCE["VPCエンドポイント<br>(SSM / EC2Messages / SSMMessages)"]
    subgraph VPC ["VPC (閉域網 / IGW・NATなし)"]
        subgraph Subnet ["プライベートサブネット"]
            VPCE -->|Session Manager接続| EC2["Amazon EC2<br>(Amazon Linux 2023)<br>パブリックIPなし"]
        end
    end
    SM["AWS Secrets Manager<br>(※本作ではリソース定義のみ /<br>閉域内からの取得検証は次作monitoringで実装)"]
```

## 3. 使用技術・AWSサービス一覧

| カテゴリ | サービス / 技術 | 用途・設計意図 |
| :--- | :--- | :--- |
| **ネットワーク** | Amazon VPC / Private Subnet | インターネットゲートウェイ（IGW）・NATを廃止した閉域網の構築 |
| **セキュリティ・接続** | VPC Endpoint / AWS Systems Manager | 踏み台サーバーやSSH（22番ポート）を使わない最小経路での閉域ログイン |
| **コンピュート** | Amazon EC2 (Amazon Linux 2023) | パブリックIPを付与しないアプリケーション・バッチ実行基盤 |
| **秘匿情報管理** | AWS Secrets Manager | DB認証情報の分離設計（※閉域網からの取得用VPCE追加と実測は次作で検証） |
| **IaC（自動化）** | Terraform (`init` / `plan` / `apply` / `destroy`) | VPC・セキュリティグループ・VPCエンドポイント・EC2（計13リソース）の一括構築・削除 |

## 4. 工夫したポイントと実務適用に向けた改善認識

1. **外部公開面を遮断した閉域ネットワーク設計**
   * 外部からの直接アクセス経路をなくすため、インターネットゲートウェイ（IGW）を設置せず、EC2インスタンスにもパブリックIPを付与しないプライベートサブネット構成としました。
2. **VPCエンドポイント経由での最小経路ログイン**
   * 閉域網内のサーバーへ安全に接続するため、3種類のSSM関連VPCエンドポイントを構築し、インターネットを経由せずAWS内部ネットワークのみで `Session Manager` 接続できる環境を実装しました。
3. **本作の課題と本番適用に向けた改善点（自己認識）**
   * **Secrets Managerへの閉域通信経路**: 本作ではSSM用エンドポイント3種のみを配置したため、閉域EC2から Secrets Manager への通信経路（`com.amazonaws.ap-northeast-1.secretsmanager` のVPCエンドポイント）が不足していました。この点は次作の `monitoring` にてエンドポイントを追加し、`get-secret-value` の疎通まで解決済みです。
   * **本番環境での設定変更手順**: 検証では `sed -i` で設定ファイルを直接書き換えましたが、実務の本番運用では事前に `cp -p` によるバックアップ取得、変更管理（レビュー承認）、および再発防止策（IaCやCI/CDでの構成管理）を実施する必要があると認識しています。

## 5. 動作確認・障害復旧エビデンス

### 1. Terraform によるリソース一括作成
`terraform apply` を実行し、VPC・セキュリティグループ・VPCエンドポイント・EC2など計13リソースをコードから自動構築しました。

<img width="1509" height="735" alt="01_terraform-apply png" src="https://github.com/user-attachments/assets/99c34d68-8335-4c3e-9d10-6c61c162b262" />


### 2. 閉域網（パブリックIPなし）の確認
EC2のコンソール画面から、`prod-closed-app-server` にパブリックIPv4アドレスが割り当てられていないことを確認しました。

<img width="1509" height="735" alt="02_ec2-closed-network png" src="https://github.com/user-attachments/assets/280a8901-dac9-4fcf-b075-9e54b7f145cc" />


### 3. 擬似障害の切り分けと設定修正による復旧
運用保守の障害対応フローを検証するため、意図的にDB接続エラー（ポート番号の不正値）を仕込み、`Session Manager` でログインしてログから原因を切り分ける手順を実施しました。

1. **ログ確認**: `tail -n 5 /var/log/app/batch.log` を実行し、`ERROR: Database connection timeout on port 3306. Check /opt/app/config.env` の出力から設定ファイルに異常があると推測。
2. **原因特定**: ログの示唆に基づき `cat /opt/app/config.env` を確認し、ポート番号が `DB_PORT=3306_INVALID` になっていることを特定。
3. **設定修正と復旧**: `sudo sed -i 's/3306_INVALID/3306/g' /opt/app/config.env` で修正後に正常疎通を確認（**ログ検知から復旧完了まで約3分で実施し、目標の10分以内を達成** / ※本番運用時は事前バックアップと変更管理を徹底）。

<img width="1509" height="735" alt="03_ssm-log-recovery png" src="https://github.com/user-attachments/assets/85d5a700-edbe-4f82-bb38-0737324f82b3" />
