#!/bin/bash
#=============================================================================
# Lab 3: Air-Gap Bridge - Test Runner
#=============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ANSIBLE_DIR="$(dirname "$SCRIPT_DIR")/ansible"

echo "=============================================="
echo "Lab 3: Air-Gap Bridge - Running Tests"
echo "=============================================="
echo ""

cd "$ANSIBLE_DIR"

# Test 1: Basic connectivity matrix
echo "=== TEST 1: Mesh Connectivity Matrix ==="
ansible-playbook -i inventory.ini ../tests/test-connectivity.yml

# Test 2: Full air-gap C2 demonstration
echo ""
echo "=== TEST 2: Full Air-Gap C2 Demo ==="
echo "To run the full demo:"
echo "  ansible-playbook -i inventory.ini demo-airgap.yml"

echo ""
echo "=============================================="
echo "Tests complete! Review results above."
echo "=============================================="
