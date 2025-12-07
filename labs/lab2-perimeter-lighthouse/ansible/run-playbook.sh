#!/bin/bash
set -e
cd "$(dirname "$0")"

if [[ ! -f inventory.ini ]]; then
    echo "FAIL inventory.ini not found. Run terraform apply first."
    exit 1
fi

mkdir -p pki
ansible-playbook -i inventory.ini site.yml "$@"
echo "PASS Lab 2 deployment complete!"
