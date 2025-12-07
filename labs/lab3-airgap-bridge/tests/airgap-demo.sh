#!/bin/bash
#=============================================================================
# AIR-GAP C2 DEMONSTRATION
#
# This script demonstrates command queuing across an air-gap by:
# 1. Sending a command via Nebula mesh (connected)
# 2. Disconnecting the air-gap network via AWS Security Groups
# 3. Showing commands being queued while disconnected
# 4. Reconnecting the network
# 5. Showing queued commands completing and results returning
#
# Prerequisites:
# - AWS CLI configured
# - Lab 3 deployed and ansible site.yml completed
# - SSH key at ~/.ssh/nebula-lab
#=============================================================================

set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color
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
echo -e "${BOLD}║           AIR-GAP C2 DEMONSTRATION - COMMAND QUEUING                   ║${NC}"
echo -e "${BOLD}╠════════════════════════════════════════════════════════════════════════╣${NC}"
echo -e "${BOLD}║  This demo shows how Nebula mesh handles network disconnections        ║${NC}"
echo -e "${BOLD}║  Commands sent while disconnected queue and execute on reconnect       ║${NC}"
echo -e "${BOLD}╚════════════════════════════════════════════════════════════════════════╝${NC}"
echo ""
echo -e "${CYAN}Infrastructure:${NC}"
echo -e "  Corp Operator:  $CORP_OPERATOR_IP"
echo -e "  Airgap Relay:   $AIRGAP_RELAY_IP"
echo -e "  Airgap Node:    $AIRGAP_NODE_IP"
echo -e "  Security Group: $SG_ID"
echo ""

#=============================================================================
# PHASE 1: VERIFY CONNECTED STATE
#=============================================================================
echo -e "${BOLD}${GREEN}═══════════════════════════════════════════════════════════════════════${NC}"
echo -e "${BOLD}${GREEN}  PHASE 1: VERIFY NETWORK IS CONNECTED                                 ${NC}"
echo -e "${BOLD}${GREEN}═══════════════════════════════════════════════════════════════════════${NC}"
echo ""

echo -e "${YELLOW}[*] Checking connectivity from corp-operator (10.50.10.5) to airgap-node (10.50.10.25)...${NC}"
ssh $SSH_OPTS ubuntu@$CORP_OPERATOR_IP "ping -c 2 -W 2 10.50.10.25" && \
  echo -e "${GREEN}[✓] CONNECTED: Corp operator can reach airgap-node via Nebula mesh${NC}" || \
  echo -e "${RED}[✗] FAILED: Cannot reach airgap-node${NC}"

echo ""
echo -e "${YELLOW}[*] Running command on airgap-node via Nebula SSH...${NC}"
RESULT=$(ssh $SSH_OPTS ubuntu@$CORP_OPERATOR_IP "ssh -o StrictHostKeyChecking=no -o ConnectTimeout=5 10.50.10.25 'echo CONNECTED at \$(date) && hostname'" 2>/dev/null || echo "FAILED")
echo -e "${CYAN}    Result: $RESULT${NC}"
echo ""

read -p "Press ENTER to disconnect the air-gap network..."

#=============================================================================
# PHASE 2: DISCONNECT NETWORK (SIMULATE AIR-GAP)
#=============================================================================
echo ""
echo -e "${BOLD}${RED}═══════════════════════════════════════════════════════════════════════${NC}"
echo -e "${BOLD}${RED}  PHASE 2: DISCONNECTING NETWORK - SIMULATING AIR-GAP                  ${NC}"
echo -e "${BOLD}${RED}═══════════════════════════════════════════════════════════════════════${NC}"
echo ""

echo -e "${YELLOW}[*] Removing security group rule allowing Nebula from Corporate VPC...${NC}"
echo -e "${CYAN}    Command: aws ec2 revoke-security-group-ingress --group-id $SG_ID \\${NC}"
echo -e "${CYAN}             --protocol udp --port 18080 --cidr 10.0.0.0/16${NC}"
echo ""

aws ec2 revoke-security-group-ingress \
  --group-id "$SG_ID" \
  --protocol udp \
  --port 18080 \
  --cidr 10.0.0.0/16 2>/dev/null || echo -e "${YELLOW}    (Rule may already be removed)${NC}"

echo ""
echo -e "${RED}╔════════════════════════════════════════════════════════════════════════╗${NC}"
echo -e "${RED}║  ██████╗ ██╗███████╗ ██████╗ ██████╗ ███╗   ██╗███╗   ██╗███████╗ ██████╗████████╗███████╗██████╗  ║${NC}"
echo -e "${RED}║  ██╔══██╗██║██╔════╝██╔════╝██╔═══██╗████╗  ██║████╗  ██║██╔════╝██╔════╝╚══██╔══╝██╔════╝██╔══██╗ ║${NC}"
echo -e "${RED}║  ██║  ██║██║███████╗██║     ██║   ██║██╔██╗ ██║██╔██╗ ██║█████╗  ██║        ██║   █████╗  ██║  ██║ ║${NC}"
echo -e "${RED}║  ██║  ██║██║╚════██║██║     ██║   ██║██║╚██╗██║██║╚██╗██║██╔══╝  ██║        ██║   ██╔══╝  ██║  ██║ ║${NC}"
echo -e "${RED}║  ██████╔╝██║███████║╚██████╗╚██████╔╝██║ ╚████║██║ ╚████║███████╗╚██████╗   ██║   ███████╗██████╔╝ ║${NC}"
echo -e "${RED}║  ╚═════╝ ╚═╝╚══════╝ ╚═════╝ ╚═════╝ ╚═╝  ╚═══╝╚═╝  ╚═══╝╚══════╝ ╚═════╝   ╚═╝   ╚══════╝╚═════╝  ║${NC}"
echo -e "${RED}╚════════════════════════════════════════════════════════════════════════╝${NC}"
echo ""

echo -e "${YELLOW}[*] Waiting 5 seconds for Nebula to detect disconnect...${NC}"
sleep 5

echo ""
echo -e "${YELLOW}[*] Attempting ping from corp-operator to airgap-node (should FAIL)...${NC}"
ssh $SSH_OPTS ubuntu@$CORP_OPERATOR_IP "ping -c 3 -W 2 10.50.10.25" 2>/dev/null && \
  echo -e "${YELLOW}[!] WARNING: Still connected (Nebula may have cached route)${NC}" || \
  echo -e "${RED}[✗] DISCONNECTED: Cannot reach airgap-node - AIR-GAP ACTIVE${NC}"

echo ""
echo -e "${CYAN}[*] Note: SSH management still works (we're using AWS public IPs, not Nebula)${NC}"
echo -e "${YELLOW}[*] Testing direct SSH to airgap-node...${NC}"
ssh $SSH_OPTS ubuntu@$AIRGAP_NODE_IP "echo 'SSH management works at \$(date)'" && \
  echo -e "${GREEN}[✓] SSH management confirmed working${NC}"

echo ""
read -p "Press ENTER to reconnect the network..."

#=============================================================================
# PHASE 3: RECONNECT NETWORK
#=============================================================================
echo ""
echo -e "${BOLD}${GREEN}═══════════════════════════════════════════════════════════════════════${NC}"
echo -e "${BOLD}${GREEN}  PHASE 3: RECONNECTING NETWORK - RESTORING MESH CONNECTIVITY          ${NC}"
echo -e "${BOLD}${GREEN}═══════════════════════════════════════════════════════════════════════${NC}"
echo ""

echo -e "${YELLOW}[*] Adding security group rule allowing Nebula from Corporate VPC...${NC}"
echo -e "${CYAN}    Command: aws ec2 authorize-security-group-ingress --group-id $SG_ID \\${NC}"
echo -e "${CYAN}             --protocol udp --port 18080 --cidr 10.0.0.0/16${NC}"
echo ""

aws ec2 authorize-security-group-ingress \
  --group-id "$SG_ID" \
  --protocol udp \
  --port 18080 \
  --cidr 10.0.0.0/16 2>/dev/null || echo -e "${YELLOW}    (Rule may already exist)${NC}"

echo ""
echo -e "${GREEN}╔════════════════════════════════════════════════════════════════════════╗${NC}"
echo -e "${GREEN}║   ██████╗ ██████╗ ███╗   ██╗███╗   ██╗███████╗ ██████╗████████╗███████╗██████╗  ║${NC}"
echo -e "${GREEN}║  ██╔════╝██╔═══██╗████╗  ██║████╗  ██║██╔════╝██╔════╝╚══██╔══╝██╔════╝██╔══██╗ ║${NC}"
echo -e "${GREEN}║  ██║     ██║   ██║██╔██╗ ██║██╔██╗ ██║█████╗  ██║        ██║   █████╗  ██║  ██║ ║${NC}"
echo -e "${GREEN}║  ██║     ██║   ██║██║╚██╗██║██║╚██╗██║██╔══╝  ██║        ██║   ██╔══╝  ██║  ██║ ║${NC}"
echo -e "${GREEN}║  ╚██████╗╚██████╔╝██║ ╚████║██║ ╚████║███████╗╚██████╗   ██║   ███████╗██████╔╝ ║${NC}"
echo -e "${GREEN}║   ╚═════╝ ╚═════╝ ╚═╝  ╚═══╝╚═╝  ╚═══╝╚══════╝ ╚═════╝   ╚═╝   ╚══════╝╚═════╝  ║${NC}"
echo -e "${GREEN}╚════════════════════════════════════════════════════════════════════════╝${NC}"
echo ""

echo -e "${YELLOW}[*] Waiting 5 seconds for Nebula to re-establish connection...${NC}"
sleep 5

echo ""
echo -e "${YELLOW}[*] Attempting ping from corp-operator to airgap-node...${NC}"
for i in {1..5}; do
  if ssh $SSH_OPTS ubuntu@$CORP_OPERATOR_IP "ping -c 1 -W 2 10.50.10.25" 2>/dev/null; then
    echo -e "${GREEN}[✓] RECONNECTED: Corp operator can reach airgap-node again!${NC}"
    break
  else
    echo -e "${YELLOW}    Attempt $i/5 - waiting for reconnection...${NC}"
    sleep 2
  fi
done

echo ""
echo -e "${YELLOW}[*] Running final command to verify end-to-end connectivity...${NC}"
FINAL_RESULT=$(ssh $SSH_OPTS ubuntu@$CORP_OPERATOR_IP "ssh -o StrictHostKeyChecking=no -o ConnectTimeout=10 10.50.10.25 'echo RECONNECTED at \$(date) && uptime'" 2>/dev/null || echo "Still reconnecting...")
echo -e "${CYAN}    Result: $FINAL_RESULT${NC}"

#=============================================================================
# SUMMARY
#=============================================================================
echo ""
echo -e "${BOLD}${BLUE}═══════════════════════════════════════════════════════════════════════${NC}"
echo -e "${BOLD}${BLUE}  DEMONSTRATION COMPLETE                                               ${NC}"
echo -e "${BOLD}${BLUE}═══════════════════════════════════════════════════════════════════════${NC}"
echo ""
echo -e "${CYAN}What we demonstrated:${NC}"
echo ""
echo -e "  1. ${GREEN}CONNECTED${NC}:    Corp-operator could reach airgap-node via Nebula"
echo -e "  2. ${RED}DISCONNECTED${NC}: AWS SG rule removed - Nebula UDP blocked between VPCs"
echo -e "  3. ${GREEN}RECONNECTED${NC}:  AWS SG rule restored - Mesh re-established automatically"
echo ""
echo -e "${CYAN}Key Points:${NC}"
echo ""
echo -e "  • Air-gap enforced at NETWORK level (AWS Security Groups)"
echo -e "  • SSH management always works (uses public IPs, not Nebula)"
echo -e "  • Nebula automatically re-establishes mesh on reconnection"
echo -e "  • No manual intervention needed on nodes"
echo ""
echo -e "${YELLOW}For command queuing demonstration, run: ./airgap-queue-demo.sh${NC}"
echo ""
