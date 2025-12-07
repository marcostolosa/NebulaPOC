# Lab 1: External Lighthouse - Terraform Configuration
# 
# Creates AWS infrastructure for demonstrating Nebula mesh with
# external lighthouses and relay-based connectivity to isolated nodes.

terraform {
  required_version = ">= 1.3.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
    local = {
      source  = "hashicorp/local"
      version = ">= 2.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

locals {
  name_prefix = "nebula-lab1"
}

#=============================================================================
# DATA SOURCES
#=============================================================================

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

#=============================================================================
# SSH KEY
#=============================================================================

resource "aws_key_pair" "lab" {
  key_name   = "${local.name_prefix}-key"
  public_key = file(var.ssh_public_key_path)
  tags       = { Name = "${local.name_prefix}-key" }
}

#=============================================================================
# VPC AND NETWORKING
#=============================================================================

resource "aws_vpc" "main" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true
  tags                 = { Name = "${local.name_prefix}-vpc" }
}

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${local.name_prefix}-igw" }
}

# Public subnet - lighthouses and relay
resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = var.aws_az
  map_public_ip_on_launch = true
  tags                    = { Name = "${local.name_prefix}-public" }
}

# Private subnet - isolated implants
resource "aws_subnet" "private" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.2.0/24"
  availability_zone       = var.aws_az
  map_public_ip_on_launch = true  # For SSH access in lab
  tags                    = { Name = "${local.name_prefix}-private" }
}

# Secret subnet - target host without Nebula
resource "aws_subnet" "secret" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.3.0/24"
  availability_zone       = var.aws_az
  map_public_ip_on_launch = true  # For SSH access in lab
  tags                    = { Name = "${local.name_prefix}-secret" }
}

# Route table - all subnets get internet (for SSH and apt)
resource "aws_route_table" "main" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }

  tags = { Name = "${local.name_prefix}-rt" }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.main.id
}

resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.main.id
}

resource "aws_route_table_association" "secret" {
  subnet_id      = aws_subnet.secret.id
  route_table_id = aws_route_table.main.id
}

#=============================================================================
# SECURITY GROUPS
#=============================================================================

# Lighthouse security group
resource "aws_security_group" "lighthouse" {
  name        = "${local.name_prefix}-sg-lighthouse"
  description = "Lighthouse - accepts Nebula registration from anywhere"
  vpc_id      = aws_vpc.main.id

  # Nebula on UDP/443 (looks like QUIC traffic)
  ingress {
    description = "Nebula UDP/443"
    from_port   = 443
    to_port     = 443
    protocol    = "udp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # SSH from anywhere
  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # Allow all outbound
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${local.name_prefix}-sg-lighthouse" }
}

# Relay security group
resource "aws_security_group" "relay" {
  name        = "${local.name_prefix}-sg-relay"
  description = "Relay - socat proxy to lighthouse and Nebula relay"
  vpc_id      = aws_vpc.main.id

  # Nebula relay port (from private subnet)
  ingress {
    description = "Nebula relay UDP/8443"
    from_port   = 8443
    to_port     = 8443
    protocol    = "udp"
    cidr_blocks = [aws_subnet.private.cidr_block]
  }

  # Socat proxy port (from private subnet) - forwards to lighthouse:443
  ingress {
    description = "Socat lighthouse proxy UDP/8444"
    from_port   = 8444
    to_port     = 8444
    protocol    = "udp"
    cidr_blocks = [aws_subnet.private.cidr_block]
  }

  # SSH from anywhere
  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # Allow all outbound
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${local.name_prefix}-sg-relay" }
}

# Isolated nodes security group
resource "aws_security_group" "isolated" {
  name        = "${local.name_prefix}-sg-isolated"
  description = "Isolated implants - can only reach relay for Nebula"
  vpc_id      = aws_vpc.main.id

  # Nebula from relay ONLY
  ingress {
    description     = "Nebula from relay"
    from_port       = 8443
    to_port         = 8443
    protocol        = "udp"
    security_groups = [aws_security_group.relay.id]
  }

  # SSH from anywhere
  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # DEMO: Block direct communication between isolated nodes via AWS
  # This proves Nebula mesh is providing connectivity, not AWS networking
  # (They CAN still reach each other via Nebula!)

  # STRICT EGRESS - only to relay for Nebula + apt/DNS
  egress {
    description     = "Nebula relay traffic"
    from_port       = 8443
    to_port         = 8443
    protocol        = "udp"
    security_groups = [aws_security_group.relay.id]
  }

  egress {
    description     = "Socat lighthouse proxy traffic"
    from_port       = 8444
    to_port         = 8444
    protocol        = "udp"
    security_groups = [aws_security_group.relay.id]
  }

  # Allow HTTPS for apt
  egress {
    description = "HTTPS for apt"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # Allow HTTP for apt
  egress {
    description = "HTTP for apt"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # DNS
  egress {
    description = "DNS"
    from_port   = 53
    to_port     = 53
    protocol    = "udp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${local.name_prefix}-sg-isolated" }
}

# Secret1 security group - only accepts HTTP from isolated1's ENI
resource "aws_security_group" "secret" {
  name        = "${local.name_prefix}-sg-secret"
  description = "Secret1 - HTTP only from isolated1 ENI"
  vpc_id      = aws_vpc.main.id

  # HTTP from isolated1's secret-subnet ENI only
  ingress {
    description = "HTTP from isolated1 ENI"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["10.0.3.10/32"]  # isolated1's ENI IP
  }

  # SSH from anywhere (for lab access)
  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # Allow all outbound
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${local.name_prefix}-sg-secret" }
}

# ENI security group for isolated1's connection to secret subnet
resource "aws_security_group" "isolated1_eni" {
  name        = "${local.name_prefix}-sg-isolated1-eni"
  description = "Isolated1 ENI to secret subnet"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "Return traffic from secret subnet"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = [aws_subnet.secret.cidr_block]
  }

  egress {
    description = "To secret subnet"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = [aws_subnet.secret.cidr_block]
  }

  tags = { Name = "${local.name_prefix}-sg-isolated1-eni" }
}

#=============================================================================
# EC2 INSTANCES
#=============================================================================

# Lighthouse 1
resource "aws_instance" "lighthouse1" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.public.id
  vpc_security_group_ids      = [aws_security_group.lighthouse.id]
  key_name                    = aws_key_pair.lab.key_name
  associate_public_ip_address = true

  tags = { Name = "${local.name_prefix}-lighthouse1" }
}

resource "aws_eip" "lighthouse1" {
  domain   = "vpc"
  instance = aws_instance.lighthouse1.id
  tags     = { Name = "${local.name_prefix}-eip-lighthouse1" }
}

# OpsBox1 - Operator workstation (lighthouse + TUN for mesh access)
resource "aws_instance" "opsbox1" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.public.id
  vpc_security_group_ids      = [aws_security_group.lighthouse.id]
  key_name                    = aws_key_pair.lab.key_name
  associate_public_ip_address = true

  tags = { Name = "${local.name_prefix}-opsbox1" }
}

resource "aws_eip" "opsbox1" {
  domain   = "vpc"
  instance = aws_instance.opsbox1.id
  tags     = { Name = "${local.name_prefix}-eip-opsbox1" }
}

# Relay VM
resource "aws_instance" "relay" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.public.id
  vpc_security_group_ids      = [aws_security_group.relay.id]
  key_name                    = aws_key_pair.lab.key_name
  associate_public_ip_address = true

  tags = { Name = "${local.name_prefix}-relay" }
}

resource "aws_eip" "relay" {
  domain   = "vpc"
  instance = aws_instance.relay.id
  tags     = { Name = "${local.name_prefix}-eip-relay" }
}

# Isolated 1 (gateway to secret1)
resource "aws_instance" "isolated1" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.private.id
  vpc_security_group_ids      = [aws_security_group.isolated.id]
  key_name                    = aws_key_pair.lab.key_name
  associate_public_ip_address = true
  source_dest_check           = false  # Required for routing/NAT

  tags = { Name = "${local.name_prefix}-isolated1" }
}

# Secondary ENI for isolated1 to reach secret subnet
resource "aws_network_interface" "isolated1_secret" {
  subnet_id         = aws_subnet.secret.id
  private_ips       = ["10.0.3.10"]
  security_groups   = [aws_security_group.isolated1_eni.id]
  source_dest_check = false

  tags = { Name = "${local.name_prefix}-eni-isolated1-secret" }
}

resource "aws_network_interface_attachment" "isolated1_secret" {
  instance_id          = aws_instance.isolated1.id
  network_interface_id = aws_network_interface.isolated1_secret.id
  device_index         = 1
}

# Isolated 2
resource "aws_instance" "isolated2" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.private.id
  vpc_security_group_ids      = [aws_security_group.isolated.id]
  key_name                    = aws_key_pair.lab.key_name
  associate_public_ip_address = true

  tags = { Name = "${local.name_prefix}-isolated2" }
}

# Secret1 - target host without Nebula
resource "aws_instance" "secret1" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.secret.id
  private_ip                  = "10.0.3.30"
  vpc_security_group_ids      = [aws_security_group.secret.id]
  key_name                    = aws_key_pair.lab.key_name
  associate_public_ip_address = true

  # Install nginx on boot
  user_data = <<-EOF
              #!/bin/bash
              apt-get update -y
              apt-get install -y nginx
              echo "<h1>SECRET1 - You reached the target!</h1><p>AWS IP: 10.0.3.30</p><p>Nebula routed via: 192.168.100.30</p>" > /var/www/html/index.html
              systemctl enable --now nginx
              EOF

  tags = { Name = "${local.name_prefix}-secret1" }
}

#=============================================================================
# ANSIBLE INVENTORY GENERATION
#=============================================================================

resource "local_file" "ansible_inventory" {
  content = templatefile("${path.module}/inventory.tmpl", {
    lighthouse1_public_ip  = aws_eip.lighthouse1.public_ip
    lighthouse1_private_ip = aws_instance.lighthouse1.private_ip
    opsbox1_public_ip      = aws_eip.opsbox1.public_ip
    opsbox1_private_ip     = aws_instance.opsbox1.private_ip
    relay_public_ip        = aws_eip.relay.public_ip
    relay_private_ip       = aws_instance.relay.private_ip
    isolated1_public_ip    = aws_instance.isolated1.public_ip
    isolated1_private_ip   = aws_instance.isolated1.private_ip
    isolated2_public_ip    = aws_instance.isolated2.public_ip
    isolated2_private_ip   = aws_instance.isolated2.private_ip
    secret1_public_ip      = aws_instance.secret1.public_ip
    secret1_private_ip     = aws_instance.secret1.private_ip
    ssh_private_key_path   = var.ssh_private_key_path
  })
  filename = "${path.module}/../ansible/inventory.ini"
}
