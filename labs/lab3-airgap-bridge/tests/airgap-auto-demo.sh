#!/bin/bash
#=============================================================================
# AIR-GAP C2 DEMONSTRATION (NON-INTERACTIVE)
#
# This script demonstrates network disconnect/reconnect without user prompts
#=============================================================================

set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'
BOLD='\033[1m'

# Get terraform outputs
cd "$(dirname "$0")/../terraform"
CORP_OPERATOR_IP=$(terraform output -json instance_ips 2>/dev/null | jq -r '.corp_operator_public')
AIRGAP_RELAY_IP=$(terraform output -json instance_ips 2>/dev/null | jq -r '.airgap_relay_public')
AIRGAP_NODE_IP=$(terraform output -json instance_ips 2>/dev/null | jq -r '.airgap_node_public')

# Get security group ID
SG_ID=$(aws ec2 describe-security-groups --filters "Name=group-name,Values=lab3-sg-airgap-relay" --query 'SecurityGroups[0].GroupId' --output text 2>/dev/null)

SSH_KEY="$HOME/.ssh/nebula-lab"
SSH_OPTS="-i $SSH_KEY -o StrictHostKeyChecking=no -o ConnectTimeout=5 -o BatchMode=yes"

echo ""
echo -e "${BOLD}╔════════════════════════════════════════════════════════════════════════╗${NC}"
echo -e "${BOLD}║           AIR-GAP C2 DEMONSTRATION - NETWORK TOGGLE                    ║${NC}"
echo -e "${BOLD}╚════════════════════════════════════════════════════════════════════════╝${NC}"
echo ""
echo -e "${CYAN}Infrastructure:${NC}"
echo -e "  Corp Operator:  $CORP_OPERATOR_IP (Nebula: 10.50.10.5)"
echo -e "  Airgap Relay:   $AIRGAP_RELAY_IP (Nebula: 10.50.10.20)"
echo -e "  Airgap Node:    $AIRGAP_NODE_IP (Nebula: 10.50.10.25)"
echo -e "  Security Group: $SG_ID"
echo ""

#=============================================================================
# PHASE 1: VERIFY CONNECTED
#=============================================================================
echo -e "${BOLD}${GREEN}═══════════════════════════════════════════════════════════════════════${NC}"
echo -e "${BOLD}${GREEN}  PHASE 1: VERIFY NETWORK CONNECTED                                    ${NC}"
echo -e "${BOLD}${GREEN}═══════════════════════════════════════════════════════════════════════${NC}"
echo ""

echo -e "${YELLOW}[*] Ping airgap-node via Nebula mesh...${NC}"
if ssh $SSH_OPTS ubuntu@$CORP_OPERATOR_IP "ping -c 2 -W 2 10.50.10.25" 2>/dev/null; then
  echo -e "${GREEN}[✓] CONNECTED: Corp operator → airgap-node via Nebula${NC}"
else
  echo -e "${RED}[✗] FAILED: Cannot reach airgap-node${NC}"
  exit 1
fi
echo ""

#=============================================================================
# PHASE 2: DISCONNECT NETWORK
#=============================================================================
echo -e "${BOLD}${RED}═══════════════════════════════════════════════════════════════════════${NC}"
echo -e "${BOLD}${RED}  PHASE 2: DISCONNECTING NETWORK (AWS Security Group)                  ${NC}"
echo -e "${BOLD}${RED}═══════════════════════════════════════════════════════════════════════${NC}"
echo ""

echo -e "${YELLOW}[*] Removing ingress rule: UDP/18080 from 10.0.0.0/16...${NC}"
aws ec2 revoke-security-group-ingress \
  --group-id "$SG_ID" \
  --protocol udp \
  --port 18080 \
  --cidr 10.0.0.0/16 2>/dev/null && echo -e "${GREEN}    Rule removed${NC}" || echo -e "${YELLOW}    Rule already removed${NC}"

echo ""
echo -e "${RED}╔══════════════════════════════════════════════════════════════════════╗${NC}"
echo -e "${RED}║                    🔴 NETWORK DISCONNECTED 🔴                        ║${NC}"
echo -e "${RED}║         AWS Security Group blocking Nebula UDP from Corporate        ║${NC}"
echo -e "${RED}╚══════════════════════════════════════════════════════════════════════╝${NC}"
echo ""

echo -e "${YELLOW}[*] Waiting 5 seconds for connection to drop...${NC}"
sleep 5

echo -e "${YELLOW}[*] Attempting ping (should timeout)...${NC}"
if timeout 10 ssh $SSH_OPTS ubuntu@$CORP_OPERATOR_IP "ping -c 3 -W 3 10.50.10.25" 2>/dev/null; then
  echo -e "${YELLOW}[!] Still connected (Nebula may have cached the route)${NC}"
else
  echo -e "${RED}[✗] TIMEOUT: Cannot reach airgap-node - AIR-GAP ACTIVE${NC}"
fi

echo ""
echo -e "${CYAN}[*] Direct SSH to airgap-node still works (management path):${NC}"
ssh $SSH_OPTS ubuntu@$AIRGAP_NODE_IP "echo '    Direct SSH OK at \$(date)'" 2>/dev/null || echo "    SSH also failed"
echo ""

#=============================================================================
# PHASE 3: RECONNECT NETWORK
#=============================================================================
echo -e "${BOLD}${GREEN}═══════════════════════════════════════════════════════════════════════${NC}"
echo -e "${BOLD}${GREEN}  PHASE 3: RECONNECTING NETWORK (AWS Security Group)                   ${NC}"
echo -e "${BOLD}${GREEN}═══════════════════════════════════════════════════════════════════════${NC}"
echo ""

echo -e "${YELLOW}[*] Adding ingress rule: UDP/18080 from 10.0.0.0/16...${NC}"
aws ec2 authorize-security-group-ingress \
  --group-id "$SG_ID" \
  --protocol udp \
  --port 18080 \
  --cidr 10.0.0.0/16 2>/dev/null && echo -e "${GREEN}    Rule added${NC}" || echo -e "${YELLOW}    Rule already exists${NC}"

echo ""
echo -e "${GREEN}╔══════════════════════════════════════════════════════════════════════╗${NC}"
echo -e "${GREEN}║                    🟢 NETWORK RECONNECTED 🟢                         ║${NC}"
echo -e "${GREEN}║         AWS Security Group now allows Nebula UDP from Corporate      ║${NC}"
echo -e "${GREEN}╚══════════════════════════════════════════════════════════════════════╝${NC}"
echo ""

echo -e "${YELLOW}[*] Waiting 10 seconds for Nebula to re-establish...${NC}"
sleep 10

echo -e "${YELLOW}[*] Testing connectivity...${NC}"
for i in {1..5}; do
  if ssh $SSH_OPTS ubuntu@$CORP_OPERATOR_IP "ping -c 1 -W 2 10.50.10.25" 2>/dev/null; then
    echo -e "${GREEN}[✓] RECONNECTED: Mesh re-established!${NC}"
    break
  fi
  echo -e "${YELLOW}    Attempt $i/5 - waiting...${NC}"
  sleep 3
done

echo ""
echo -e "${YELLOW}[*] Final verification - running command on airgap-node via Nebula:${NC}"
ssh $SSH_OPTS ubuntu@$CORP_OPERATOR_IP "ssh -o StrictHostKeyChecking=no -o ConnectTimeout=10 -o BatchMode=yes 10.50.10.25 'echo \"SUCCESS at \$(date)\" && hostname && uptime'" 2>/dev/null || echo "Command execution still reconnecting..."

echo ""
echo -e "${BOLD}${BLUE}═══════════════════════════════════════════════════════════════════════${NC}"
echo -e "${BOLD}${BLUE}  DEMONSTRATION COMPLETE                                               ${NC}"
echo -e "${BOLD}${BLUE}═══════════════════════════════════════════════════════════════════════${NC}"
echo ""
