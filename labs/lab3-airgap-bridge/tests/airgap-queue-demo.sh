#!/bin/bash
#=============================================================================
# AIR-GAP COMMAND QUEUING DEMONSTRATION
#
# This script demonstrates how commands queue during air-gap and execute
# when connectivity is restored. Uses a simple file-based queue to show
# the concept clearly.
#
# Flow:
# 1. Create command queue on airgap-node
# 2. DISCONNECT network
# 3. Queue commands (written to file while disconnected)  
# 4. RECONNECT network
# 5. Watch commands execute and results return
#=============================================================================

set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
MAGENTA='\033[0;35m'
NC='\033[0m'
BOLD='\033[1m'

# Get terraform outputs
cd "$(dirname "$0")/../terraform"
CORP_OPERATOR_IP=$(terraform output -json instance_ips 2>/dev/null | jq -r '.corp_operator_public')
AIRGAP_NODE_IP=$(terraform output -json instance_ips 2>/dev/null | jq -r '.airgap_node_public')

# Get security group ID
SG_ID=$(aws ec2 describe-security-groups --filters "Name=group-name,Values=lab3-sg-airgap-relay" --query 'SecurityGroups[0].GroupId' --output text 2>/dev/null)

SSH_KEY="$HOME/.ssh/nebula-lab"
SSH_OPTS="-i $SSH_KEY -o StrictHostKeyChecking=no -o ConnectTimeout=5 -o BatchMode=yes"

clear
echo ""
echo -e "${BOLD}${MAGENTA}╔════════════════════════════════════════════════════════════════════════╗${NC}"
echo -e "${BOLD}${MAGENTA}║       COMMAND QUEUING ACROSS AIR-GAP DEMONSTRATION                     ║${NC}"
echo -e "${BOLD}${MAGENTA}╠════════════════════════════════════════════════════════════════════════╣${NC}"
echo -e "${BOLD}${MAGENTA}║  Demonstrates: Commands queued → Network restored → Results returned  ║${NC}"
echo -e "${BOLD}${MAGENTA}╚════════════════════════════════════════════════════════════════════════╝${NC}"
echo ""
echo -e "${CYAN}Hosts:${NC}"
echo -e "  Corp Operator (you): $CORP_OPERATOR_IP → Nebula 10.50.10.5"
echo -e "  Airgap Node (target): $AIRGAP_NODE_IP → Nebula 10.50.10.25"
echo ""

#=============================================================================
# SETUP: Create command queue system on airgap-node
#=============================================================================
echo -e "${BOLD}${BLUE}═══════════════════════════════════════════════════════════════════════${NC}"
echo -e "${BOLD}${BLUE}  SETUP: Installing command queue system on airgap-node               ${NC}"
echo -e "${BOLD}${BLUE}═══════════════════════════════════════════════════════════════════════${NC}"
echo ""

echo -e "${YELLOW}[*] Creating queue directories and processor script...${NC}"
ssh $SSH_OPTS ubuntu@$AIRGAP_NODE_IP 'bash -s' << 'SETUP_EOF'
# Create queue directories
mkdir -p /tmp/c2_queue/{pending,completed,results}

# Create the queue processor script
cat > /tmp/c2_queue/processor.sh << 'PROCESSOR'
#!/bin/bash
# C2 Command Queue Processor
# Runs in background, processes commands from pending/ to completed/

QUEUE_DIR="/tmp/c2_queue"
LOG="/tmp/c2_queue/processor.log"

echo "[$(date)] Queue processor started" >> $LOG

while true; do
    for cmd_file in $QUEUE_DIR/pending/*.cmd 2>/dev/null; do
        [ -e "$cmd_file" ] || continue
        
        cmd_id=$(basename "$cmd_file" .cmd)
        cmd=$(cat "$cmd_file")
        
        echo "[$(date)] Processing command $cmd_id: $cmd" >> $LOG
        
        # Execute command and capture output
        result=$($cmd 2>&1)
        
        # Save result
        echo "$result" > "$QUEUE_DIR/results/${cmd_id}.result"
        
        # Move to completed
        mv "$cmd_file" "$QUEUE_DIR/completed/"
        
        echo "[$(date)] Completed command $cmd_id" >> $LOG
    done
    sleep 1
done
PROCESSOR

chmod +x /tmp/c2_queue/processor.sh

# Start processor in background (if not already running)
pkill -f "processor.sh" 2>/dev/null || true
nohup /tmp/c2_queue/processor.sh > /dev/null 2>&1 &

# Clean any old files
rm -f /tmp/c2_queue/pending/* /tmp/c2_queue/completed/* /tmp/c2_queue/results/* 2>/dev/null || true

echo "Queue system ready"
SETUP_EOF

echo -e "${GREEN}[✓] Queue system installed on airgap-node${NC}"
echo ""

#=============================================================================
# PHASE 1: VERIFY CONNECTED - Send test command
#=============================================================================
echo -e "${BOLD}${GREEN}═══════════════════════════════════════════════════════════════════════${NC}"
echo -e "${BOLD}${GREEN}  PHASE 1: CONNECTED - Verify baseline connectivity                   ${NC}"
echo -e "${BOLD}${GREEN}═══════════════════════════════════════════════════════════════════════${NC}"
echo ""

echo -e "${YELLOW}[*] Sending test command via Nebula mesh...${NC}"
TEST_CMD="echo 'BASELINE TEST at $(date +%H:%M:%S)' && hostname && whoami"
echo -e "${CYAN}    Command: $TEST_CMD${NC}"

ssh $SSH_OPTS ubuntu@$CORP_OPERATOR_IP "ssh -o StrictHostKeyChecking=no -o ConnectTimeout=5 10.50.10.25 \"$TEST_CMD\"" 2>/dev/null && \
  echo -e "${GREEN}[✓] Baseline test successful - mesh is working${NC}" || \
  echo -e "${RED}[✗] Baseline test failed${NC}"

echo ""
read -p "Press ENTER to disconnect network and queue commands..."

#=============================================================================
# PHASE 2: DISCONNECT & QUEUE COMMANDS
#=============================================================================
echo ""
echo -e "${BOLD}${RED}═══════════════════════════════════════════════════════════════════════${NC}"
echo -e "${BOLD}${RED}  PHASE 2: NETWORK DISCONNECTED - Queuing commands                     ${NC}"
echo -e "${BOLD}${RED}═══════════════════════════════════════════════════════════════════════${NC}"
echo ""

# Disconnect
echo -e "${YELLOW}[*] Removing security group rule (disconnecting air-gap network)...${NC}"
aws ec2 revoke-security-group-ingress \
  --group-id "$SG_ID" \
  --protocol udp \
  --port 18080 \
  --cidr 10.0.0.0/16 2>/dev/null || true

echo ""
echo -e "${RED}╔══════════════════════════════════════════╗${NC}"
echo -e "${RED}║     🔴 NETWORK DISCONNECTED 🔴          ║${NC}"
echo -e "${RED}║     Air-gap simulation active            ║${NC}"
echo -e "${RED}╚══════════════════════════════════════════╝${NC}"
echo ""

sleep 3

echo -e "${YELLOW}[*] Verifying disconnect (ping should fail)...${NC}"
ssh $SSH_OPTS ubuntu@$CORP_OPERATOR_IP "ping -c 2 -W 2 10.50.10.25" 2>/dev/null && \
  echo -e "${YELLOW}[!] Still connected (cached route)${NC}" || \
  echo -e "${RED}[✗] Confirmed disconnected - Nebula unreachable${NC}"

echo ""
echo -e "${CYAN}Now queuing commands via direct SSH (simulating pre-staged commands)...${NC}"
echo -e "${CYAN}In a real scenario, these would be queued before the air-gap.${NC}"
echo ""

# Queue commands directly via SSH management (bypassing Nebula)
CMD1="whoami && id"
CMD2="cat /etc/hostname && uname -a"  
CMD3="df -h / && free -m | head -3"
CMD4="ls -la /home/ubuntu && date"

echo -e "${YELLOW}[*] Queuing Command 1: ${CYAN}$CMD1${NC}"
ssh $SSH_OPTS ubuntu@$AIRGAP_NODE_IP "echo '$CMD1' > /tmp/c2_queue/pending/cmd_001.cmd"
sleep 1

echo -e "${YELLOW}[*] Queuing Command 2: ${CYAN}$CMD2${NC}"
ssh $SSH_OPTS ubuntu@$AIRGAP_NODE_IP "echo '$CMD2' > /tmp/c2_queue/pending/cmd_002.cmd"
sleep 1

echo -e "${YELLOW}[*] Queuing Command 3: ${CYAN}$CMD3${NC}"
ssh $SSH_OPTS ubuntu@$AIRGAP_NODE_IP "echo '$CMD3' > /tmp/c2_queue/pending/cmd_003.cmd"
sleep 1

echo -e "${YELLOW}[*] Queuing Command 4: ${CYAN}$CMD4${NC}"
ssh $SSH_OPTS ubuntu@$AIRGAP_NODE_IP "echo '$CMD4' > /tmp/c2_queue/pending/cmd_004.cmd"

echo ""
echo -e "${MAGENTA}╔══════════════════════════════════════════════════════════════════════╗${NC}"
echo -e "${MAGENTA}║  4 COMMANDS QUEUED - Processor is executing them locally             ║${NC}"
echo -e "${MAGENTA}║  Results stored in /tmp/c2_queue/results/ on airgap-node             ║${NC}"
echo -e "${MAGENTA}║  BUT: Operator cannot retrieve them (network disconnected!)          ║${NC}"
echo -e "${MAGENTA}╚══════════════════════════════════════════════════════════════════════╝${NC}"
echo ""

echo -e "${YELLOW}[*] Checking queue status on airgap-node (via direct SSH)...${NC}"
ssh $SSH_OPTS ubuntu@$AIRGAP_NODE_IP 'bash -s' << 'CHECK_EOF'
sleep 2  # Let processor catch up
echo ""
echo "PENDING:   $(ls /tmp/c2_queue/pending/*.cmd 2>/dev/null | wc -l) commands"
echo "COMPLETED: $(ls /tmp/c2_queue/completed/*.cmd 2>/dev/null | wc -l) commands"  
echo "RESULTS:   $(ls /tmp/c2_queue/results/*.result 2>/dev/null | wc -l) results waiting"
echo ""
CHECK_EOF

echo -e "${YELLOW}[*] Attempting to retrieve results via Nebula (should FAIL)...${NC}"
timeout 5 ssh $SSH_OPTS ubuntu@$CORP_OPERATOR_IP "ssh -o StrictHostKeyChecking=no -o ConnectTimeout=3 10.50.10.25 'cat /tmp/c2_queue/results/cmd_001.result'" 2>/dev/null && \
  echo -e "${YELLOW}[!] Unexpectedly succeeded${NC}" || \
  echo -e "${RED}[✗] Cannot retrieve results - NETWORK DISCONNECTED${NC}"

echo ""
read -p "Press ENTER to reconnect network and retrieve results..."

#=============================================================================
# PHASE 3: RECONNECT & RETRIEVE RESULTS
#=============================================================================
echo ""
echo -e "${BOLD}${GREEN}═══════════════════════════════════════════════════════════════════════${NC}"
echo -e "${BOLD}${GREEN}  PHASE 3: NETWORK RECONNECTED - Retrieving queued results            ${NC}"
echo -e "${BOLD}${GREEN}═══════════════════════════════════════════════════════════════════════${NC}"
echo ""

# Reconnect
echo -e "${YELLOW}[*] Adding security group rule (reconnecting air-gap network)...${NC}"
aws ec2 authorize-security-group-ingress \
  --group-id "$SG_ID" \
  --protocol udp \
  --port 18080 \
  --cidr 10.0.0.0/16 2>/dev/null || true

echo ""
echo -e "${GREEN}╔══════════════════════════════════════════╗${NC}"
echo -e "${GREEN}║     🟢 NETWORK RECONNECTED 🟢           ║${NC}"
echo -e "${GREEN}║     Mesh re-establishing...              ║${NC}"
echo -e "${GREEN}╚══════════════════════════════════════════╝${NC}"
echo ""

echo -e "${YELLOW}[*] Waiting for Nebula mesh to re-establish (10 seconds)...${NC}"
sleep 10

echo -e "${YELLOW}[*] Testing connectivity...${NC}"
for i in {1..5}; do
  if ssh $SSH_OPTS ubuntu@$CORP_OPERATOR_IP "ping -c 1 -W 2 10.50.10.25" 2>/dev/null; then
    echo -e "${GREEN}[✓] Mesh reconnected!${NC}"
    break
  fi
  echo -e "${YELLOW}    Attempt $i/5...${NC}"
  sleep 2
done

echo ""
echo -e "${BOLD}${CYAN}═══════════════════════════════════════════════════════════════════════${NC}"
echo -e "${BOLD}${CYAN}  RETRIEVING QUEUED COMMAND RESULTS VIA NEBULA MESH                   ${NC}"
echo -e "${BOLD}${CYAN}═══════════════════════════════════════════════════════════════════════${NC}"
echo ""

for i in 1 2 3 4; do
  cmd_num=$(printf "%03d" $i)
  echo -e "${MAGENTA}┌─────────────────────────────────────────────────────────────────────┐${NC}"
  echo -e "${MAGENTA}│  RESULT ${i}: Command cmd_${cmd_num}                                        │${NC}"
  echo -e "${MAGENTA}├─────────────────────────────────────────────────────────────────────┤${NC}"
  
  result=$(ssh $SSH_OPTS ubuntu@$CORP_OPERATOR_IP "ssh -o StrictHostKeyChecking=no -o ConnectTimeout=10 10.50.10.25 'cat /tmp/c2_queue/results/cmd_${cmd_num}.result 2>/dev/null'" 2>/dev/null || echo "Failed to retrieve")
  
  echo "$result" | while read line; do
    echo -e "${CYAN}│  $line${NC}"
  done
  echo -e "${MAGENTA}└─────────────────────────────────────────────────────────────────────┘${NC}"
  echo ""
done

#=============================================================================
# SUMMARY
#=============================================================================
echo ""
echo -e "${BOLD}${BLUE}═══════════════════════════════════════════════════════════════════════${NC}"
echo -e "${BOLD}${BLUE}  DEMONSTRATION COMPLETE                                               ${NC}"
echo -e "${BOLD}${BLUE}═══════════════════════════════════════════════════════════════════════${NC}"
echo ""
echo -e "${CYAN}Timeline:${NC}"
echo ""
echo -e "  1. ${GREEN}BASELINE${NC}: Verified connectivity via Nebula mesh"
echo -e "  2. ${RED}DISCONNECTED${NC}: AWS Security Group rule removed"
echo -e "  3. ${YELLOW}COMMANDS QUEUED${NC}: 4 commands written to queue"
echo -e "  4. ${YELLOW}EXECUTED LOCALLY${NC}: Processor ran commands while disconnected"
echo -e "  5. ${GREEN}RECONNECTED${NC}: AWS Security Group rule restored"
echo -e "  6. ${GREEN}RESULTS RETRIEVED${NC}: All 4 results returned via Nebula"
echo ""
echo -e "${CYAN}Key Insight:${NC}"
echo -e "  Commands executed on airgap-node while it was disconnected from"
echo -e "  the corp network. Results were stored locally and retrieved when"
echo -e "  connectivity was restored. This is the foundation of air-gap C2."
echo ""
