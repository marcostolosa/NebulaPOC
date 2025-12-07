#!/bin/bash
# Lab 2: Run connectivity tests
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ANSIBLE_DIR="${SCRIPT_DIR}/../ansible"

cd "${ANSIBLE_DIR}"

if [[ ! -f inventory.ini ]]; then
    echo "FAIL inventory.ini not found!"
    echo "   Run 'terraform apply' first."
    exit 1
fi

echo "=============================================="
echo "Lab 2: Internal Lighthouse + Dynamic Discovery"
echo "=============================================="
echo ""

ansible-playbook -i inventory.ini "${SCRIPT_DIR}/test-connectivity.yml" "$@"

echo ""
echo "=============================================="
echo "Tests complete! Review results above."
echo "=============================================="
