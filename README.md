<img width="1509" height="735" alt="FireShot Capture 719 - インスタンス - EC2 - New Project_ -  562984408789-qirshxud ap-northeast-1 console aws amazon com" src="https://github.com/user-attachments/assets/f449bc76-3d51-454d-b05d-958d8312dad0" />Terraformを使った閉域網AWS環境の構築と障害復旧手順


概要

本番環境を想定し、外部インターネットから遮断された閉域網（プライベートサブネット）のAWS基盤を Terraform で構築しました。
また、構築後の運用保守を見据えて、VPCエンドポイント経由でサーバーへログインし、アプリケーションのログ調査から設定修正・復旧までの一連の手順を確認しています。

構成図





構成のポイント

• Terraformによるコード化： 手作業ではなく Terraform（init / plan / apply / destroy）を使い、VPCからEC2まで一括で作成・削除できるようにしています。

• 完全閉域網のネットワーク設計： インターネットゲートウェイ（IGW）を置かず、EC2にもパブリックIPを振らない構成にすることで、外部からの直接アクセスを防いでいます。

• VPCエンドポイント経由のログイン： インターネットを通さず、AWS内部の専用経路（VPCエンドポイント）経由で Session Manager からサーバーに接続できるようにしています。

• 認証情報の分離（Secrets Manager）： DBの接続パスワードなどをコードに直接書かず、Secrets Manager に逃がして管理しています。

動作確認と障害復旧の手順


1. Terraformでのリソース作成

terraform apply を実行し、ネットワーク・セキュリティグループ・VPCエンドポイント・EC2など計13リソースを作成しました。
<img width="1509" height="735" alt="FireShot Capture 718 - CloudShell - New Project_ -  562984408789-qirshxud ap-northeast-1 console aws amazon com" src="https://github.com/user-attachments/assets/ed78660c-26de-4d0e-a16b-35d49723a0b1" />



2. 閉域網（パブリックIPなし）の確認

EC2のコンソール画面から、prod-closed-app-server にパブリックIPv4アドレスが割り当てられていないことを確認しました。
<img width="1509" height="735" alt="FireShot Capture 719 - インスタンス - EC2 - New Project_ -  562984408789-qirshxud ap-northeast-1 console aws amazon com" src="https://github.com/user-attachments/assets/b71b364d-7f04-4136-8068-af519545e2df" />



3. ログ調査と設定修正による復旧

Session Manager でサーバーに入り、エラーを出していたバッチ処理の原因調査と復旧を行いました。
1. ログ確認： tail -n 5 /var/log/app/batch.log でDB接続のタイムアウトエラーを確認。
2. 原因特定： cat /opt/app/config.env を確認し、ポート番号が DB_PORT=3306_INVALID になっていることを特定。
3. 設定修正： sudo sed -i で DB_PORT=3306 に書き換えて復旧。
<img width="1509" height="735" alt="FireShot Capture 720 - i-016d060c1aaf0c114 session - Session Manager - システムマネージャー - New Pr_ -  562984408789-qirshxud ap-northeast-1 console aws amazon com" src="https://github.com/user-attachments/assets/5e7d1362-99a9-4f51-b913-d9fba861b0e7" />
