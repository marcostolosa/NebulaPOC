# Nebula Mesh VPN - Red Team Training Labs

**Reading Time: ~5 minutes per lab**

Links for this post:
- Main Article: [Mesh-Aware Implants](../docs/mesh-aware-implants.md)
- GitHub Repo: [Link](https://github.com/BaffledJimmy/NebulaPOC/)

---

## Introduction – The Why

Point-to-point pivoting is operationally fragile. Lose one node and everything downstream becomes orphaned. State-level actors solved this decades ago with mesh architectures - Snake/Uroburos being the most documented example.

These labs demonstrate mesh networking concepts using Slack's Nebula. Each lab builds on the previous, introducing new patterns for handling increasingly restrictive network conditions.

The infrastructure deploys to AWS in ~2 minutes. Tests verify connectivity via Ansible. You can watch traffic flow through relays via tcpdump and understand exactly how routing decisions are made.

---

## IP Addressing Standard

All labs use consistent Nebula overlay addressing:

| Nebula IP | Role |
|-----------|------|
| 10.50.10.5 | Operator workstation |
| 10.50.10.6 | Secondary operator |
| 10.50.10.10 | Primary lighthouse/relay |
| 10.50.10.20 | Relay/bridge node |
| 10.50.10.21-25 | Isolated/implant nodes |
| 192.168.100.0/24 | unsafe_routes to non-Nebula hosts |

## Available Labs

| Lab | Status | Description |
|-----|--------|-------------|
| [Lab 1](lab1-external-lighthouse/) | ✅ Ready | External Lighthouse with OpsBox |
| [Lab 2](lab2-perimeter-lighthouse/) | ✅ Ready | Internal Lighthouse with Dynamic Discovery |
| [Lab 3](lab3-airgap-bridge/) | ✅ Ready | Air-Gap Bridge with Single Lighthouse Model |

## Lab Summaries

### Lab 1: External Lighthouse with OpsBox
External C2 infrastructure model where operators access the internal mesh from outside:
- **lighthouse1** (10.50.10.5): Discovery server only (no TUN)
- **opsbox1** (10.50.10.6): Lighthouse + TUN for operator mesh access
- **relay** (10.50.10.10): Socat proxies bridge isolated nodes to external lighthouses
- **isolated1/2** (10.50.10.20/21): Target nodes
- Demonstrates external operator access via OpsBox1

### Lab 2: Internal Lighthouse with Dynamic Discovery  
Stealth model with no external Nebula traffic:
- **lighthouse** (10.50.10.10): Acts as BOTH lighthouse AND relay (unprivileged!)
- **relay** (10.50.10.20): Bridge to isolated network
- **isolated1** (10.50.10.21): Target node with unsafe_routes to secret1
- Uses **dynamic peer discovery** - only ONE static_host_map entry needed
- **No external Nebula traffic** - all discovery internal

### Lab 3: Air-Gap Bridge with Single Lighthouse Model
**NEW PATTERN**: Single lighthouse serves entire mesh across VPCs

```
CORPORATE VPC                    AIR-GAP VPC
┌─────────────────┐             ┌─────────────────┐
│ corp-lighthouse │◄───────────►│  airgap-relay   │
│  10.50.10.10    │   Nebula    │  10.50.10.20    │
│  am_lighthouse  │    UDP      │  am_relay ONLY  │
│  am_relay       │             │  (NOT lighthouse)│
│  (NO TUN)       │             │       │         │
│                 │             │       ▼         │
│ corp-operator   │             │  airgap-node    │
│  10.50.10.5     │             │  10.50.10.25    │
└─────────────────┘             │       │         │
                                │       ▼         │
                                │  airgap-target  │
                                │  Via: 192.168.  │
                                │       100.50    │
                                └─────────────────┘
```

**Key Insight: Security Groups Enforce Relay (Real Air-Gap!)**
- ALL nodes discover peers via corp-lighthouse
- airgap-node security group ONLY allows UDP from 172.16.0.0/16
- Traffic to airgap-node is **ALWAYS relayed** (verified via tcpdump)

**Verified paths (tcpdump confirmed)**:
| Source → Dest | Path | Reason |
|---------------|------|--------|
| operator → lighthouse | DIRECT | Same VPC |
| operator → airgap-relay | DIRECT | VPC peering allows |
| operator → airgap-node | **VIA RELAY** | Security group blocks direct! |
| airgap-relay → airgap-target | LOCAL NAT | unsafe_routes |

## Key Differences

| Feature | Lab 1 (External) | Lab 2 (Internal) | Lab 3 (Air-Gap) |
|---------|------------------|------------------|-----------------|
| Lighthouse Location | External internet | Internal DMZ | Single (corporate) |
| Discovery | Static mapping | Dynamic | Dynamic (single lighthouse) |
| External Traffic | Yes | None | Corporate VPC only |
| Air-Gap Support | No | No | Yes |
| Relay vs Lighthouse | Separate | Combined | Separate (relay ≠ lighthouse) |
| **Relay Enforcement** | **Security Groups** | **Security Groups** | **Security Groups** |

## Security Group Enforcement (All Labs)

**All labs enforce relay routing via AWS Security Groups:**

| Lab | Isolated Node SG | Allows Nebula From |
|-----|------------------|-------------------|
| Lab 1 | `isolated` | `relay` security group only |
| Lab 2 | `isolated` | `relay` security group only |
| Lab 3 | `airgap_node` | `172.16.0.0/16` (air-gap VPC) only |

This ensures traffic to isolated/implant nodes **MUST** traverse the relay chain - direct connections are blocked at the network level.

## Prerequisites

- AWS account with programmatic access
- Terraform >= 1.3.0
- Ansible >= 2.12
- SSH key pair at `~/.ssh/nebula-lab`

## Quick Setup

```bash
# 1. Create SSH key for labs (if needed)
ssh-keygen -t ed25519 -f ~/.ssh/nebula-lab -N ""

# 2. Set AWS credentials
export AWS_ACCESS_KEY_ID="your-key-id"
export AWS_SECRET_ACCESS_KEY="your-secret-key"
export AWS_DEFAULT_REGION="eu-central-1"

# 3. Deploy a lab
cd labX-name/terraform
terraform init && terraform apply -auto-approve
sleep 60
cd ../ansible && ansible-playbook -i inventory.ini site.yml

# 4. Run tests
ansible-playbook -i inventory.ini ../tests/test-connectivity.yml

# 5. Destroy when done
cd ../terraform && terraform destroy -auto-approve
```

## Deployment Model Comparison

| Model | Best For | Avoid When |
|-------|----------|------------|
| **Lab 1** | External C2, initial access | Egress heavily monitored |
| **Lab 2** | Post-exploitation, stealth | Need external C2 path |
| **Lab 3** | Air-gap scenarios, resilience | Simple environments |

## Privilege Levels

All labs demonstrate **unprivileged lighthouse operation**:
- Lighthouse runs as normal user with `tun.disabled: true`
- No root access needed for lighthouse/relay discovery functions
- Only nodes needing TUN interface require CAP_NET_ADMIN

## unsafe_routes

All labs demonstrate routing to non-Nebula hosts:
- Target host has no Nebula installed
- Accessed via virtual IP (192.168.100.x) through gateway node
- Gateway performs DNAT/SNAT to real IP

## Key Learnings

1. **Lighthouse ≠ Relay**: Lighthouses handle discovery; relays forward traffic
2. **Discovery ≠ Traffic**: All discovery via lighthouse; traffic takes best path
3. **Punchy**: Nebula tries direct paths even after relay handshake
4. **Single Lighthouse OK**: One lighthouse can serve entire multi-VPC mesh

**In a real implant scenario**, you would embed this UDP forwarding capability in the implant itself rather than using socat as a separate process.
