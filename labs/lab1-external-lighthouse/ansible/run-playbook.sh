#!/bin/bash
# Lab 1: Run Ansible playbook to configure Nebula mesh
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

# Check inventory exists
if [[ ! -f inventory.ini ]]; then
    echo "FAIL inventory.ini not found!"
    echo "   Run 'terraform apply' first to generate it."
    exit 1
fi

# Create PKI directory if it doesn't exist
mkdir -p pki

echo "=============================================="
echo "Lab 1: External Lighthouse - Ansible Deployment"
echo "=============================================="
echo ""

# Run playbook
ansible-playbook -i inventory.ini site.yml "$@"

echo ""
echo "=============================================="
echo "PASS Deployment complete!"
echo "=============================================="
echo ""
echo "Next steps:"
echo "  1. Run tests: ./run-tests.sh"
echo "  2. SSH to hosts and explore the mesh"
echo ""
