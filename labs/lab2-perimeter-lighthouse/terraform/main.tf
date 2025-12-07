# Lab 2: Internal Lighthouse with Dynamic Discovery
#
# KEY DIFFERENCE FROM LAB 1:
# - Relay acts as BOTH lighthouse AND relay (am_lighthouse: true, am_relay: true)
# - Isolated nodes use DYNAMIC peer discovery via lighthouse, NOT static_host_map for peers
# - Only ONE static_host_map entry needed: the relay-lighthouse itself
# - OpsBox1 is in "external" subnet (simulated internet) with Nebula mesh access
#
# This demonstrates Nebula's dynamic discovery vs Lab 1's static mapping approach.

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
  name_prefix = "nebula-lab2"
}

#=============================================================================
# DATA SOURCES
#=============================================================================

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]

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

# External subnet - simulated "internet" for operator (opsbox1)
resource "aws_subnet" "external" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.0.0/24"
  availability_zone       = var.aws_az
  map_public_ip_on_launch = true
  tags                    = { Name = "${local.name_prefix}-external" }
}

# DMZ/Perimeter subnet - relay-lighthouse only
resource "aws_subnet" "dmz" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = var.aws_az
  map_public_ip_on_launch = true
  tags                    = { Name = "${local.name_prefix}-dmz" }
}

# Private subnet - isolated nodes (implants)
resource "aws_subnet" "private" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.2.0/24"
  availability_zone       = var.aws_az
  map_public_ip_on_launch = true
  tags                    = { Name = "${local.name_prefix}-private" }
}

# Secret subnet - target host without Nebula
resource "aws_subnet" "secret" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.3.0/24"
  availability_zone       = var.aws_az
  map_public_ip_on_launch = true
  tags                    = { Name = "${local.name_prefix}-secret" }
}

# Route table
resource "aws_route_table" "main" {
  vpc_id = aws_vpc.main.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }
  tags = { Name = "${local.name_prefix}-rt" }
}

resource "aws_route_table_association" "external" {
  subnet_id      = aws_subnet.external.id
  route_table_id = aws_route_table.main.id
}

resource "aws_route_table_association" "dmz" {
  subnet_id      = aws_subnet.dmz.id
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

# OpsBox security group - SSH + Nebula (external operator with mesh access)
resource "aws_security_group" "opsbox" {
  name        = "${local.name_prefix}-sg-opsbox"
  description = "OpsBox - External operator workstation with Nebula mesh access"
  vpc_id      = aws_vpc.main.id

  # SSH for operator access
  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # Nebula from relay (relay initiates connection back)
  ingress {
    description     = "Nebula from relay"
    from_port       = 8443
    to_port         = 8443
    protocol        = "udp"
    security_groups = [aws_security_group.relay.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${local.name_prefix}-sg-opsbox" }
}

# Relay-Lighthouse security group - accepts Nebula from VPC + external opsbox
resource "aws_security_group" "relay" {
  name        = "${local.name_prefix}-sg-relay"
  description = "Relay-Lighthouse - Nebula from VPC and external"
  vpc_id      = aws_vpc.main.id

  # Nebula from entire VPC (relay is lighthouse for all nodes)
  ingress {
    description = "Nebula from VPC"
    from_port   = 8443
    to_port     = 8443
    protocol    = "udp"
    cidr_blocks = ["10.0.0.0/16"]
  }

  # SSH
  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${local.name_prefix}-sg-relay" }
}

# Isolated nodes security group - ONLY allows Nebula from relay!
resource "aws_security_group" "isolated" {
  name        = "${local.name_prefix}-sg-isolated"
  description = "Isolated nodes - Nebula from relay ONLY (enforces relay routing)"
  vpc_id      = aws_vpc.main.id

  # Nebula from relay ONLY - enforces traffic via relay
  ingress {
    description     = "Nebula from relay ONLY - enforces relay routing"
    from_port       = 8443
    to_port         = 8443
    protocol        = "udp"
    security_groups = [aws_security_group.relay.id]
  }

  # SSH
  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${local.name_prefix}-sg-isolated" }
}

# Secret security group - HTTP from isolated1 ENI only
resource "aws_security_group" "secret" {
  name        = "${local.name_prefix}-sg-secret"
  description = "Secret1 - HTTP from isolated1 ENI"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "HTTP from isolated1 ENI"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["10.0.3.10/32"]
  }

  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${local.name_prefix}-sg-secret" }
}

# Security group for isolated1's secondary ENI (to secret subnet)
resource "aws_security_group" "isolated1_eni" {
  name        = "${local.name_prefix}-sg-isolated1-eni"
  description = "Isolated1 ENI to secret subnet"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "Return traffic from secret"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["10.0.3.0/24"]
  }

  egress {
    description = "To secret subnet"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["10.0.3.0/24"]
  }

  tags = { Name = "${local.name_prefix}-sg-isolated1-eni" }
}

#=============================================================================
# EC2 INSTANCES
#=============================================================================

# OpsBox 1 - External operator workstation (simulated internet)
resource "aws_instance" "opsbox1" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.external.id
  vpc_security_group_ids = [aws_security_group.opsbox.id]
  key_name               = aws_key_pair.lab.key_name
  tags                   = { Name = "${local.name_prefix}-opsbox1" }
}

# Elastic IP for opsbox1 (stable address for operator SSH)
resource "aws_eip" "opsbox1" {
  instance = aws_instance.opsbox1.id
  domain   = "vpc"
  tags     = { Name = "${local.name_prefix}-eip-opsbox1" }
}

# Relay-Lighthouse - in DMZ (acts as both lighthouse AND relay)
resource "aws_instance" "relay" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.dmz.id
  vpc_security_group_ids = [aws_security_group.relay.id]
  key_name               = aws_key_pair.lab.key_name
  tags                   = { Name = "${local.name_prefix}-relay" }
}

# Isolated 1 - in private subnet (implant with gateway capability)
resource "aws_instance" "isolated1" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.private.id
  vpc_security_group_ids = [aws_security_group.isolated.id]
  key_name               = aws_key_pair.lab.key_name
  tags                   = { Name = "${local.name_prefix}-isolated1" }
}

# Secondary ENI for isolated1 to reach secret subnet
resource "aws_network_interface" "isolated1_secret" {
  subnet_id         = aws_subnet.secret.id
  private_ips       = ["10.0.3.10"]
  security_groups   = [aws_security_group.isolated1_eni.id]
  source_dest_check = false
  tags              = { Name = "${local.name_prefix}-eni-isolated1-secret" }
}

resource "aws_network_interface_attachment" "isolated1_secret" {
  instance_id          = aws_instance.isolated1.id
  network_interface_id = aws_network_interface.isolated1_secret.id
  device_index         = 1
}

# Isolated 2 - in private subnet (standard implant)
resource "aws_instance" "isolated2" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.private.id
  vpc_security_group_ids = [aws_security_group.isolated.id]
  key_name               = aws_key_pair.lab.key_name
  tags                   = { Name = "${local.name_prefix}-isolated2" }
}

# Secret 1 - target without Nebula
resource "aws_instance" "secret1" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.secret.id
  private_ip             = "10.0.3.30"
  vpc_security_group_ids = [aws_security_group.secret.id]
  key_name               = aws_key_pair.lab.key_name

  user_data = <<-EOF
    #!/bin/bash
    apt-get update -y
    apt-get install -y nginx
    echo "<h1>SECRET1 - Lab 2</h1><p>Reached via DYNAMIC discovery through internal lighthouse!</p><p>AWS IP: $(hostname -I | awk '{print $1}')</p>" > /var/www/html/index.html
    systemctl enable --now nginx
  EOF

  tags = { Name = "${local.name_prefix}-secret1" }
}

#=============================================================================
# ANSIBLE INVENTORY
#=============================================================================

resource "local_file" "ansible_inventory" {
  content = templatefile("${path.module}/inventory.tmpl", {
    opsbox1_public_ip    = aws_eip.opsbox1.public_ip
    opsbox1_private_ip   = aws_instance.opsbox1.private_ip
    relay_public_ip      = aws_instance.relay.public_ip
    relay_private_ip     = aws_instance.relay.private_ip
    isolated1_public_ip  = aws_instance.isolated1.public_ip
    isolated1_private_ip = aws_instance.isolated1.private_ip
    isolated2_public_ip  = aws_instance.isolated2.public_ip
    isolated2_private_ip = aws_instance.isolated2.private_ip
    secret1_public_ip    = aws_instance.secret1.public_ip
    secret1_private_ip   = aws_instance.secret1.private_ip
    ssh_private_key_path = var.ssh_private_key_path
  })
  filename = "${path.module}/../ansible/inventory.ini"
}

#=============================================================================
# OUTPUTS
#=============================================================================

output "opsbox1_public_ip" {
  value = aws_eip.opsbox1.public_ip
}

output "relay_public_ip" {
  value = aws_instance.relay.public_ip
}

output "isolated1_public_ip" {
  value = aws_instance.isolated1.public_ip
}

output "isolated2_public_ip" {
  value = aws_instance.isolated2.public_ip
}

output "topology" {
  value = <<-EOF
  
  Lab 2: Internal Lighthouse with Dynamic Discovery
  ==================================================
  
  External Subnet (10.0.0.0/24) - Simulated Internet:
    opsbox1:     ${aws_instance.opsbox1.private_ip} (EIP: ${aws_eip.opsbox1.public_ip}) → Nebula 10.50.10.6 (OPERATOR ACCESS!)
  
  DMZ/Perimeter Subnet (10.0.1.0/24):
    relay:       ${aws_instance.relay.private_ip} → Nebula 10.50.10.10 (LIGHTHOUSE + RELAY!)
  
  Private Subnet (10.0.2.0/24):
    isolated1:   ${aws_instance.isolated1.private_ip} → Nebula 10.50.10.20 (gateway to secret1)
    isolated2:   ${aws_instance.isolated2.private_ip} → Nebula 10.50.10.21
  
  Secret Subnet (10.0.3.0/24):
    secret1:     ${aws_instance.secret1.private_ip} (no Nebula) → 192.168.100.30 via unsafe_routes
  
  KEY DIFFERENCES FROM LAB 1:
  - Relay acts as LIGHTHOUSE (am_lighthouse: true) for DYNAMIC peer discovery
  - Isolated nodes only need ONE static_host_map entry (relay), not all peers
  - Peers discover each other via lighthouse, not static config
  - OpsBox1 is EXTERNAL but connects to internal lighthouse via relay
  - NO socat needed - opsbox connects directly to relay's public IP
  
  EOF
}

output "ssh_commands" {
  value = <<-EOF
  
# SSH to each host:
ssh -i ~/.ssh/nebula-lab ubuntu@${aws_eip.opsbox1.public_ip}   # opsbox1 (operator + Nebula)
ssh -i ~/.ssh/nebula-lab ubuntu@${aws_instance.relay.public_ip}        # relay (lighthouse)
ssh -i ~/.ssh/nebula-lab ubuntu@${aws_instance.isolated1.public_ip}    # isolated1
ssh -i ~/.ssh/nebula-lab ubuntu@${aws_instance.isolated2.public_ip}    # isolated2
ssh -i ~/.ssh/nebula-lab ubuntu@${aws_instance.secret1.public_ip}      # secret1
  
EOF
}
