# Lab 3: Air-Gap Bridge with Command Queuing

**Reading Time: ~15 minutes**

Links for this lab:
- Terraform: [Link](terraform/)
- Ansible: [Link](ansible/)
- Demo: [Link](ansible/demo-airgap.yml)

---

## Introduction – The Why

Air-gapped networks present a classic challenge: how do you maintain access when connectivity is intermittent or severed? This lab demonstrates **store-and-forward C2** using a mobile "mule" node that carries commands across the air-gap.

The key insights are:
1. **Mesh networks survive disconnection** - Nebula re-establishes when connectivity returns
2. **Command queuing enables async operations** - Queue commands while connected, execute while disconnected
3. **Mobile nodes bridge air-gaps** - A node that physically moves (or simulates it) can exfiltrate data

The air-gap is simulated using iptables to block Nebula UDP traffic. The mobile-node can still reach the airgap-target via AWS networking (SSH), but cannot communicate with the mesh.

---

## Architecture

```
┌─────────────────────────────────────────────────────────────────────┐
│  SINGLE VPC (10.0.0.0/16)                                           │
│                                                                     │
│  EXTERNAL SUBNET (10.0.0.0/24) - Simulated Internet                 │
│  ┌─────────────────┐                                                │
│  │     opsbox      │  EXTERNAL Operator workstation                 │
│  │  10.50.10.6     │  Connects via relay's PUBLIC IP                │
│  │  (has TUN)      │  Sends commands, retrieves results             │
│  └────────┬────────┘                                                │
│           │ Nebula mesh (via relay public IP)                       │
│                                                                     │
│  DMZ SUBNET (10.0.1.0/24) - Perimeter                               │
│  ┌────────▼────────┐                                                │
│  │     relay       │  Lighthouse + Relay                            │
│  │  10.50.10.10    │  am_lighthouse: true, am_relay: true           │
│  │  (NO TUN)       │  UDP/8443                                      │
│  └────────┬────────┘                                                │
│           │ Nebula mesh                                             │
│  ┌────────▼────────┐                                                │
│  │  mobile-node    │  The "mule" that moves between networks        │
│  │  10.50.10.20    │  Carries commands to air-gap, returns results  │
│  │  (has TUN)      │  UDP/8443 (blocked via iptables to simulate    │
│  │                 │           air-gap)                             │
│  └────────┬────────┘                                                │
│           │ SSH (AWS networking, not Nebula)                        │
│                                                                     │
│  PRIVATE SUBNET (10.0.2.0/24) - Air-Gap Zone                        │
│  ┌────────▼────────┐                                                │
│  │ airgap-target   │  Target in air-gapped zone                     │
│  │  (NO Nebula)    │  SSH access ONLY from mobile-node              │
│  │  Secret data    │  Contains secret codes to exfiltrate           │
│  └─────────────────┘                                                │
│                                                                     │
└─────────────────────────────────────────────────────────────────────┘

KEY: OpsBox is EXTERNAL (like Lab 2) - connects via relay's PUBLIC IP
```

---

## Demo Flow

The `demo-airgap.yml` playbook demonstrates the full air-gap bridging scenario:

### Phase 1: Verify Mesh Connectivity
- Confirm opsbox can ping mobile-node (10.50.10.20) via Nebula

### Phase 2: Queue Command
- Operator writes command to `/c2/pending/mission-001.cmd` on mobile-node
- Command specifies: SSH to airgap-target, run `/secret/gather-intel.sh`

### Phase 3: Disconnect (Simulate Air-Gap)
- iptables blocks UDP/8443 on mobile-node
- Verify opsbox CANNOT reach mobile-node anymore

### Phase 4: Execute in Air-Gap
- Mobile-node reads queued command
- SSHs to airgap-target (still works via AWS networking)
- Executes gather-intel.sh, captures output with timestamp
- Moves command to `/c2/completed/`

### Phase 5: Reconnect
- iptables rules removed
- **Nebula automatically re-establishes mesh** (NO restart required!)
- Demonstrates self-healing mesh behavior
- Verify opsbox CAN reach mobile-node again

### Phase 6: Retrieve Results
- Opsbox reads results from mobile-node via Nebula mesh
- Secret codes (Alpha, Bravo, Charlie) prove data exfiltration worked
- Timestamps prove execution happened during disconnected period

---

## Node Configurations

### relay (10.50.10.10) - Lighthouse + Relay

```yaml
lighthouse:
  am_lighthouse: true     # THE lighthouse
relay:
  am_relay: true          # Also a relay
  use_relays: false       # Doesn't use other relays
tun:
  disabled: true          # NO TUN - just discovery + forwarding
listen:
  port: 8443
```

### opsbox (10.50.10.6) - EXTERNAL Operator Workstation

```yaml
# NOTE: OpsBox is in EXTERNAL subnet (simulated internet)
# It connects to relay via PUBLIC IP, not private IP
lighthouse:
  am_lighthouse: false
  hosts: ["10.50.10.10"]
relay:
  use_relays: true
  relays: ["10.50.10.10"]
static_host_map:
  "10.50.10.10": ["<relay_PUBLIC_IP>:8443"]  # PUBLIC IP!
tun:
  dev: nebula0            # HAS TUN - operator access
listen:
  port: 8443
```

### mobile-node (10.50.10.20) - The Mule

```yaml
lighthouse:
  am_lighthouse: false
  hosts: ["10.50.10.10"]
relay:
  use_relays: true
  relays: ["10.50.10.10"]
tun:
  dev: nebula0            # HAS TUN - carries data
listen:
  port: 8443
```

---

## Deployment

```bash
# 1. Deploy infrastructure
cd terraform
terraform init && terraform apply -auto-approve

# 2. Wait for instances
sleep 60

# 3. Configure Nebula mesh
cd ../ansible
ansible-playbook -i inventory.ini site.yml

# 4. Run the air-gap demo
ansible-playbook -i inventory.ini demo-airgap.yml
```

---

## Key Takeaways

1. **Store-and-Forward C2** - Queue commands while connected, execute while disconnected
2. **Mesh Survives Disconnection** - Nebula re-establishes when connectivity returns  
3. **Mobile Nodes Bridge Air-Gaps** - A node that physically moves can exfiltrate data
4. **External Operator** - OpsBox is external (like Lab 2), connects via relay's public IP
5. **Dynamic Discovery** - Single lighthouse serves entire mesh
6. **iptables Simulation** - Blocking UDP/8443 simulates air-gap transition

---

## Cleanup

```bash
cd terraform
terraform destroy -auto-approve
```
