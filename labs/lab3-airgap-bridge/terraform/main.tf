#=============================================================================
# LAB 3: AIR-GAP BRIDGE DEMONSTRATION
#=============================================================================
# 
# This lab demonstrates command queuing across an air-gap using a "mobile node"
# that moves between corporate and air-gapped networks.
#
# Architecture:
#
#   External Subnet (10.0.0.0/24) - Simulated Internet
#   └── opsbox (10.0.0.x)      - Nebula 10.50.10.6  - EXTERNAL Operator
#
#   DMZ Subnet (10.0.1.0/24) - Perimeter
#   ├── relay (10.0.1.x)       - Nebula 10.50.10.10 - Lighthouse + relay
#   └── mobile-node (10.0.1.x) - Nebula 10.50.10.20 - The "mule" that moves
#
#   Private Subnet (10.0.2.0/24) - Air-Gap Zone
#   └── airgap-target (10.0.2.x) - NO Nebula - Secret data here
#
# The opsbox is EXTERNAL (simulated internet) and connects via relay's PUBLIC IP.
# The mobile-node simulates "moving" to the air-gap by blocking Nebula UDP
# via iptables. It can still reach airgap-target via AWS networking.
#
#=============================================================================

terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

#=============================================================================
# DATA SOURCES
#=============================================================================

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }
}

#=============================================================================
# VPC & NETWORKING (Single VPC - consistent with Lab 1/2)
#=============================================================================

resource "aws_vpc" "main" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = {
    Name = "nebula-lab3-vpc"
    Lab  = "lab3-airgap"
  }
}

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "nebula-lab3-igw"
  }
}

# External Subnet - Simulated Internet (opsbox only)
resource "aws_subnet" "external" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.0.0/24"
  availability_zone       = "${var.aws_region}a"
  map_public_ip_on_launch = true

  tags = {
    Name = "nebula-lab3-external"
  }
}

# DMZ Subnet - Perimeter (relay, mobile-node)
resource "aws_subnet" "dmz" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = "${var.aws_region}a"
  map_public_ip_on_launch = true

  tags = {
    Name = "nebula-lab3-dmz"
  }
}

# Private Subnet - Air-Gap Zone (airgap-target only)
resource "aws_subnet" "private" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = "10.0.2.0/24"
  availability_zone = "${var.aws_region}a"

  tags = {
    Name = "nebula-lab3-private-airgap"
  }
}

# Route table for public subnet
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.igw.id
  }

  tags = {
    Name = "nebula-lab3-public-rt"
  }
}

resource "aws_route_table_association" "external" {
  subnet_id      = aws_subnet.external.id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "dmz" {
  subnet_id      = aws_subnet.dmz.id
  route_table_id = aws_route_table.public.id
}

# Private subnet also uses public route table (for direct SSH to airgap-target)
# The air-gap is simulated via iptables, not network isolation
resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.public.id
}

# Note: NAT Gateway removed - airgap-target now has public IP for easy Ansible deployment

#=============================================================================
# SSH KEY
#=============================================================================

resource "aws_key_pair" "lab" {
  key_name   = "nebula-lab3-key"
  public_key = file("~/.ssh/nebula-lab.pub")
}

#=============================================================================
# SECURITY GROUPS
#=============================================================================

# Opsbox Security Group (EXTERNAL - simulated internet)
resource "aws_security_group" "opsbox" {
  name        = "nebula-lab3-opsbox"
  description = "Opsbox - EXTERNAL operator (simulated internet)"
  vpc_id      = aws_vpc.main.id

  # SSH from anywhere
  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # Nebula UDP from relay (responses come back via relay)
  ingress {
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

  tags = {
    Name = "nebula-lab3-opsbox-sg"
  }
}

# Relay Security Group (Lighthouse)
resource "aws_security_group" "relay" {
  name        = "nebula-lab3-relay"
  description = "Relay/Lighthouse - mesh coordinator"
  vpc_id      = aws_vpc.main.id

  # SSH from anywhere
  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # Nebula UDP from anywhere (opsbox connects via PUBLIC IP)
  ingress {
    from_port   = 8443
    to_port     = 8443
    protocol    = "udp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "nebula-lab3-relay-sg"
  }
}

# Mobile Node Security Group
resource "aws_security_group" "mobile" {
  name        = "nebula-lab3-mobile"
  description = "Mobile node - moves between networks"
  vpc_id      = aws_vpc.main.id

  # SSH from anywhere
  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # Nebula UDP from relay
  ingress {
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

  tags = {
    Name = "nebula-lab3-mobile-sg"
  }
}

# Airgap Target Security Group
resource "aws_security_group" "airgap_target" {
  name        = "nebula-lab3-airgap-target"
  description = "Air-gap target - NO Nebula, SSH from mobile only"
  vpc_id      = aws_vpc.main.id

  # SSH from public subnet (mobile-node and management via NAT)
  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["10.0.0.0/16"]
  }

  # SSH from anywhere for initial Ansible config (via NAT gateway)
  # In real air-gap this would be locked down
  ingress {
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

  tags = {
    Name = "nebula-lab3-airgap-target-sg"
  }
}

#=============================================================================
# EC2 INSTANCES
#=============================================================================

# Opsbox - EXTERNAL Operator workstation (simulated internet)
resource "aws_instance" "opsbox" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = "t3.micro"
  key_name               = aws_key_pair.lab.key_name
  subnet_id              = aws_subnet.external.id
  vpc_security_group_ids = [aws_security_group.opsbox.id]

  tags = {
    Name = "nebula-lab3-opsbox"
    Role = "opsbox"
  }
}

# Relay - Lighthouse + Relay (DMZ)
resource "aws_instance" "relay" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = "t3.micro"
  key_name               = aws_key_pair.lab.key_name
  subnet_id              = aws_subnet.dmz.id
  vpc_security_group_ids = [aws_security_group.relay.id]

  tags = {
    Name = "nebula-lab3-relay"
    Role = "relay"
  }
}

# Mobile Node - The "mule" that moves between networks (DMZ)
resource "aws_instance" "mobile" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = "t3.micro"
  key_name               = aws_key_pair.lab.key_name
  subnet_id              = aws_subnet.dmz.id
  vpc_security_group_ids = [aws_security_group.mobile.id]

  tags = {
    Name = "nebula-lab3-mobile"
    Role = "mobile"
  }
}

# Airgap Target - The secret data lives here (NO Nebula)
# Has public IP for easy Ansible deployment, but mobile-node connects via PRIVATE IP
# The "air-gap" is simulated by iptables blocking Nebula, not by network isolation
resource "aws_instance" "airgap_target" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = "t3.micro"
  key_name                    = aws_key_pair.lab.key_name
  subnet_id                   = aws_subnet.private.id
  vpc_security_group_ids      = [aws_security_group.airgap_target.id]
  associate_public_ip_address = true

  tags = {
    Name = "nebula-lab3-airgap-target"
    Role = "airgap-target"
  }
}

#=============================================================================
# OUTPUTS
#=============================================================================

output "architecture" {
  value = <<-EOT

    ╔══════════════════════════════════════════════════════════════════════════╗
    ║  LAB 3: AIR-GAP BRIDGE DEMONSTRATION                                     ║
    ╠══════════════════════════════════════════════════════════════════════════╣
    ║                                                                          ║
    ║  Single VPC (10.0.0.0/16) - Same structure as Lab 1/2                    ║
    ║                                                                          ║
    ║  PUBLIC SUBNET (10.0.1.0/24) - DMZ                                       ║
    ║  ├── opsbox       ${aws_instance.opsbox.private_ip} (Pub: ${aws_instance.opsbox.public_ip})
    ║  │                Nebula: 10.50.10.6 - Operator workstation              ║
    ║  │                                                                       ║
    ║  ├── relay        ${aws_instance.relay.private_ip} (Pub: ${aws_instance.relay.public_ip})
    ║  │                Nebula: 10.50.10.10 - Lighthouse + relay               ║
    ║  │                                                                       ║
    ║  └── mobile-node  ${aws_instance.mobile.private_ip} (Pub: ${aws_instance.mobile.public_ip})
    ║                   Nebula: 10.50.10.20 - The "mule" that moves            ║
    ║                                                                          ║
    ║  PRIVATE SUBNET (10.0.2.0/24) - AIR-GAP ZONE                             ║
    ║  └── airgap-target  ${aws_instance.airgap_target.private_ip} (NO public IP)
    ║                     NO Nebula - Contains secret data                     ║
    ║                     Only accessible via SSH from mobile-node             ║
    ║                                                                          ║
    ╠══════════════════════════════════════════════════════════════════════════╣
    ║  DEMO FLOW:                                                              ║
    ║  1. CONNECTED: opsbox → mobile-node via Nebula ✓                        ║
    ║  2. QUEUE: Operator sends command to mobile-node                         ║
    ║  3. DISCONNECT: mobile-node blocks Nebula (simulates air-gap move)       ║
    ║  4. EXECUTE: mobile-node SSHs to airgap-target, retrieves secret         ║
    ║  5. RECONNECT: mobile-node allows Nebula (returns to corp network)       ║
    ║  6. RETRIEVE: opsbox reads results from mobile-node via Nebula           ║
    ╚══════════════════════════════════════════════════════════════════════════╝

  EOT
}

output "ssh_commands" {
  value = <<-EOT

    === SSH Commands (Direct AWS Access) ===
    ssh -i ~/.ssh/nebula-lab ubuntu@${aws_instance.opsbox.public_ip}      # opsbox
    ssh -i ~/.ssh/nebula-lab ubuntu@${aws_instance.relay.public_ip}       # relay
    ssh -i ~/.ssh/nebula-lab ubuntu@${aws_instance.mobile.public_ip}      # mobile-node

    # airgap-target (via mobile-node as jump host):
    ssh -i ~/.ssh/nebula-lab -J ubuntu@${aws_instance.mobile.public_ip} ubuntu@${aws_instance.airgap_target.private_ip}

  EOT
}

output "nebula_ips" {
  value = <<-EOT

    === Nebula Overlay Network (10.50.10.0/24) ===
    opsbox:        10.50.10.6   (EXTERNAL - connects via relay public IP)
    relay:         10.50.10.10  (lighthouse + relay)
    mobile-node:   10.50.10.20  (bridge to air-gap)
    airgap-target: NO NEBULA (SSH only from mobile-node)

  EOT
}

# Outputs for Ansible inventory generation
output "opsbox_public_ip" {
  value = aws_instance.opsbox.public_ip
}

output "relay_public_ip" {
  value = aws_instance.relay.public_ip
}

output "mobile_public_ip" {
  value = aws_instance.mobile.public_ip
}

output "airgap_target_public_ip" {
  value = aws_instance.airgap_target.public_ip
}

output "airgap_target_private_ip" {
  value = aws_instance.airgap_target.private_ip
}

output "mobile_private_ip" {
  value = aws_instance.mobile.private_ip
}

#=============================================================================
# ANSIBLE INVENTORY GENERATION
#=============================================================================

resource "local_file" "ansible_inventory" {
  content = templatefile("${path.module}/inventory.tmpl", {
    opsbox_public_ip         = aws_instance.opsbox.public_ip
    opsbox_private_ip        = aws_instance.opsbox.private_ip
    relay_public_ip          = aws_instance.relay.public_ip
    relay_private_ip         = aws_instance.relay.private_ip
    mobile_public_ip         = aws_instance.mobile.public_ip
    mobile_private_ip        = aws_instance.mobile.private_ip
    airgap_target_public_ip  = aws_instance.airgap_target.public_ip
    airgap_target_private_ip = aws_instance.airgap_target.private_ip
    ssh_private_key_path     = var.ssh_private_key_path
  })
  filename = "${path.module}/../ansible/inventory.ini"
}
