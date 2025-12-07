#!/bin/bash
# Lab 1: Run connectivity tests
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ANSIBLE_DIR="${SCRIPT_DIR}/../ansible"

cd "${ANSIBLE_DIR}"

# Check inventory exists
if [[ ! -f inventory.ini ]]; then
    echo "FAIL inventory.ini not found!"
    echo "   Run 'terraform apply' first."
    exit 1
fi

echo "=============================================="
echo "Lab 1: External Lighthouse - Running Tests"
echo "=============================================="
echo ""

# Run test playbook
ansible-playbook -i inventory.ini "${SCRIPT_DIR}/test-connectivity.yml" "$@"

echo ""
echo "=============================================="
echo "Tests complete! Review results above."
echo "=============================================="
