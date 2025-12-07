#!/bin/bash
# Generate Ansible inventory from Terraform outputs

cd "$(dirname "$0")/../terraform"

# Get outputs
OPSBOX_IP=$(terraform output -raw opsbox_public_ip)
RELAY_IP=$(terraform output -raw relay_public_ip)
MOBILE_IP=$(terraform output -raw mobile_public_ip)
AIRGAP_TARGET_IP=$(terraform output -raw airgap_target_private_ip)

cd ../ansible

cat > inventory.ini << EOF
# Lab 3: Air-Gap Bridge Demonstration
# Generated from Terraform outputs

[opsbox]
opsbox ansible_host=${OPSBOX_IP}

[relay]
relay ansible_host=${RELAY_IP}

[mobile_node]
mobile-node ansible_host=${MOBILE_IP}

[airgap_target]
airgap-target ansible_host=${AIRGAP_TARGET_IP} ansible_ssh_common_args='-o ProxyJump=ubuntu@${MOBILE_IP}'

[all:vars]
ansible_user=ubuntu
ansible_ssh_private_key_file=~/.ssh/nebula-lab
ansible_python_interpreter=/usr/bin/python3
EOF

echo "Inventory generated at ansible/inventory.ini"
echo ""
cat inventory.ini
