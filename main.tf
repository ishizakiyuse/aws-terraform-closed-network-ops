terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = "ap-northeast-1"
}

# 1. VPC & 完全閉域網（プライベートサブネットのみ・IGWなし）
resource "aws_vpc" "private_vpc" {
  cidr_block           = "10.3.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags = { Name = "prod-closed-network-vpc" }
}

resource "aws_subnet" "private_subnet_1a" {
  vpc_id            = aws_vpc.private_vpc.id
  cidr_block        = "10.3.1.0/24"
  availability_zone = "ap-northeast-1a"
  tags = { Name = "prod-private-subnet-1a" }
}

# 2. 閉域網用セキュリティグループ（外部からのインバウンド完全遮断）
resource "aws_security_group" "private_ec2_sg" {
  name        = "prod-private-ec2-sg"
  description = "Zero inbound from internet, allow HTTPS to VPC Endpoints"
  vpc_id      = aws_vpc.private_vpc.id

  egress {
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["10.3.0.0/16"]
  }
}

resource "aws_security_group" "vpce_sg" {
  name        = "prod-vpce-sg"
  description = "Allow HTTPS from Private EC2 to VPC Endpoints"
  vpc_id      = aws_vpc.private_vpc.id

  ingress {
    from_port       = 443
    to_port         = 443
    protocol        = "tcp"
    security_groups = [aws_security_group.private_ec2_sg.id]
  }
}

# 3. インターネットを通らない専用線（VPCエンドポイント x 3）
resource "aws_vpc_endpoint" "ssm" {
  vpc_id              = aws_vpc.private_vpc.id
  service_name        = "com.amazonaws.ap-northeast-1.ssm"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.private_subnet_1a.id]
  security_group_ids  = [aws_security_group.vpce_sg.id]
  private_dns_enabled = true
}

resource "aws_vpc_endpoint" "ssmmessages" {
  vpc_id              = aws_vpc.private_vpc.id
  service_name        = "com.amazonaws.ap-northeast-1.ssmmessages"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.private_subnet_1a.id]
  security_group_ids  = [aws_security_group.vpce_sg.id]
  private_dns_enabled = true
}

resource "aws_vpc_endpoint" "ec2messages" {
  vpc_id              = aws_vpc.private_vpc.id
  service_name        = "com.amazonaws.ap-northeast-1.ec2messages"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [aws_subnet.private_subnet_1a.id]
  security_group_ids  = [aws_security_group.vpce_sg.id]
  private_dns_enabled = true
}

# 4. 本番用秘密情報管理（Secrets Manager：DBパスワードをコードに書かない実務設計）
resource "aws_secretsmanager_secret" "db_secret" {
  name                    = "prod-db-credentials-demo"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "db_secret_val" {
  secret_id     = aws_secretsmanager_secret.db_secret.id
  secret_string = jsonencode({ username = "admin", password = "SuperSecureProdPassword2026!" })
}

# 5. 最小権限IAMロール & 閉域網EC2インスタンス（パブリックIPなし）
resource "aws_iam_role" "closed_ec2_role" {
  name = "prod-closed-ec2-ssm-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "https://amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm_attach" {
  role       = aws_iam_role.closed_ec2_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "closed_ec2_profile" {
  name = "prod-closed-ec2-profile"
  role = aws_iam_role.closed_ec2_role.name
}

data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_instance" "private_server" {
  ami                         = data.aws_ssm_parameter.al2023.value
  instance_type               = "t3.micro"
  subnet_id                   = aws_subnet.private_subnet_1a.id
  vpc_security_group_ids      = [aws_security_group.private_ec2_sg.id]
  iam_instance_profile        = aws_iam_instance_profile.closed_ec2_profile.name
  associate_public_ip_address = false

  # 運用保守ミッション用：疑似アプリケーション（バッチサービス）のセットアップ
  user_data = <<-USERDATA
              #!/bin/bash
              mkdir -p /opt/app /var/log/app
              cat << 'SCRIPT' > /opt/app/batch_worker.sh
              #!/bin/bash
              while true; do
                echo "[$(date)] ERROR: Database connection timeout on port 3306. Check /opt/app/config.env" >> /var/log/app/batch.log
                sleep 10
              done
              SCRIPT
              chmod +x /opt/app/batch_worker.sh
              echo "DB_PORT=3306_INVALID" > /opt/app/config.env
              nohup /opt/app/batch_worker.sh >/dev/null 2>&1 &
              USERDATA

  tags = { Name = "prod-closed-app-server" }
}

output "private_instance_id" {
  value = aws_instance.private_server.id
}
