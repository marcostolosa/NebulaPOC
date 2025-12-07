# Lab 1: External Lighthouse with OpsBox

**Reading Time: ~10 minutes**

Links for this lab:
- Terraform: [Link](terraform/)
- Ansible: [Link](ansible/)
- Tests: [Link](tests/)

---

## Introduction – The Why

External C2 infrastructure is the traditional model: your lighthouses live on infrastructure you control, and implants beacon out to them. This lab demonstrates how operators SSH to an external opsbox and gain full mesh access to internal targets.

The key insight is that **lighthouse1 handles discovery but has no TUN** - it can't participate in the mesh data plane. **opsbox1** is where operators work - it has both lighthouse functionality AND a TUN interface for actual mesh traffic.

---

## Architecture

```
┌─────────────────────────────────────────────────────────────────────────┐
│                         EXTERNAL INFRASTRUCTURE                          │
│                                                                          │
│  ┌─────────────────┐  ┌─────────────────┐                               │
│  │  LIGHTHOUSE1    │  │  OPSBOX1        │                               │
│  │  Discovery only │  │  Lighthouse+TUN │  ◄── Operators SSH here      │
│  │  NO TUN         │  │  HAS TUN!       │      then access mesh         │
│  │  Nebula: .5     │  │  Nebula: .6     │                               │
│  └────────┬────────┘  └────────┬────────┘                               │
│           │                    │                                         │
│           │    UDP/443         │    UDP/443                              │
└───────────┼────────────────────┼─────────────────────────────────────────┘
            │                    │
            ▼                    ▼
┌─────────────────────────────────────────────────────────────────────────┐
│                    TARGET DMZ (Public Subnet)                            │
│                                                                          │
│  ┌─────────────────────────────────────────────────────────────────┐    │
│  │  RELAY (runs as UNPRIVILEGED user!)                              │    │
│  │  Nebula: 10.50.10.10                                             │    │
│  │                                                                  │    │
│  │  Services (user-mode systemd):                                   │    │
│  │  • socat UDP/8443 → Lighthouse1:443                             │    │
│  │  • socat UDP/8443 → OpsBox1:443                                 │    │
│  │  • nebula-relay UDP/8443 (am_relay: true)                      │    │
│  └──────────────────────────┬──────────────────────────────────────┘    │
└─────────────────────────────┼────────────────────────────────────────────┘
                              │
                              ▼
┌─────────────────────────────────────────────────────────────────────────┐
│                    TARGET PRIVATE SUBNET                                 │
│                                                                          │
│  ┌─────────────────┐           ┌─────────────────┐                      │
│  │  ISOLATED1      │◄─────────►│  ISOLATED2      │  Mesh via Nebula     │
│  │  Nebula: .20    │  Nebula   │  Nebula: .21    │                      │
│  │  Gateway        │           │                 │                      │
│  └────────┬────────┘           └─────────────────┘                      │
│           │                                                              │
│           │ DNAT 192.168.100.30 → 10.0.3.30                             │
│           ▼                                                              │
│  ┌─────────────────────────────────────────────────────────────────┐    │
│  │  SECRET1 (NO Nebula)                                             │    │
│  │  AWS: 10.0.3.30  │  Via unsafe_routes: 192.168.100.30           │    │
│  └─────────────────────────────────────────────────────────────────┘    │
└─────────────────────────────────────────────────────────────────────────┘
```

## Key Features

### External Operator Access
Operators SSH to OpsBox1, then have full mesh access:
```bash
# From operator laptop
ssh -i ~/.ssh/nebula-lab ubuntu@<opsbox1_public_ip>

# Now on OpsBox1, can reach internal targets via Nebula
ping 10.50.10.20   # isolated1
ping 10.50.10.21   # isolated2
curl http://192.168.100.30  # secret1 via unsafe_routes
```

### Socat Proxy Caveat
The relay uses socat UDP proxies to forward Nebula traffic from isolated nodes to external lighthouses. This is needed because:
- Isolated nodes are in a private subnet
- They cannot reach external public IPs directly
- Socat bridges the gap

**In a real implant scenario**, you would embed this UDP forwarding capability in the implant itself rather than using socat as a separate process.

### Privilege Levels

| Node | Privilege | Why |
|------|-----------|-----|
| lighthouse1 | Root | Systemd system service |
| opsbox1 | Root | Needs TUN for mesh access |
| relay | **Unprivileged** | User service, no TUN needed |
| isolated1/2 | Root | Needs TUN for routing |

### Relay Routing Enforcement (Security Groups)

Traffic to isolated nodes is **enforced** to go through the relay via AWS Security Groups:

```hcl
# isolated security group - ONLY allows Nebula from relay!
resource "aws_security_group" "isolated" {
  ingress {
    from_port       = 8443
    protocol        = "udp"
    security_groups = [aws_security_group.relay.id]  # ONLY from relay!
  }
}
```

**Verified via tcpdump:** When opsbox1 pings isolated1, traffic goes:
```
opsbox1 → relay → isolated1   (NOT direct opsbox1 → isolated1)
```

This simulates a real scenario where implants can only be reached through the relay infrastructure.

## Deployment

```bash
# 1. Deploy infrastructure
cd terraform
terraform init
terraform apply -auto-approve

# 2. Wait for instances (~60 seconds)
sleep 60

# 3. Configure Nebula mesh
cd ../ansible
ansible-playbook -i inventory.ini site.yml

# 4. Run tests
cd ../tests
./run-tests.sh

# 5. Destroy when done
cd ../terraform
terraform destroy -auto-approve
```

## Nebula IP Assignments

| Node | Nebula IP | Role |
|------|-----------|------|
| lighthouse1 | 10.50.10.5 | Discovery only |
| opsbox1 | 10.50.10.6 | Lighthouse + operator access |
| relay | 10.50.10.10 | Traffic relay |
| isolated1 | 10.50.10.20 | Implant + gateway |
| isolated2 | 10.50.10.21 | Implant |
| secret1 | 192.168.100.30 | Via unsafe_routes (see note below) |

### Note: unsafe_routes NAT (AWS Lab Limitation)

In this lab, `secret1` has an AWS IP (`10.0.3.30`) but is exposed via unsafe_routes as `192.168.100.30`. This requires **NAT on isolated1**:

```bash
# On isolated1:
iptables -t nat -A PREROUTING -d 192.168.100.30 -j DNAT --to 10.0.3.30
iptables -t nat -A POSTROUTING -d 10.0.3.0/24 -j SNAT --to-source 10.0.3.10
```

**This NAT is an AWS limitation, not a Nebula requirement!**

In real-world scenarios where targets actually have 192.168.x.x IPs (common in corporate networks), **no NAT is needed** - just IP forwarding:
```bash
sysctl -w net.ipv4.ip_forward=1
```

AWS VPCs don't allow mixing 10.x.x.x primary CIDR with 192.168.x.x subnets, hence the workaround.

## Testing

The test suite verifies:
1. All Nebula services running
2. OpsBox1 has TUN (lighthouse1 does NOT)
3. Mesh connectivity from isolated nodes
4. Traffic routes via nebula0
5. Secret1 accessible via unsafe_routes
6. **External operator access from OpsBox1**

## Pros & Cons

| Aspect | Pro | Con |
|--------|-----|-----|
| **External Access** | Operators access mesh from outside | External beaconing is detectable |
| **C2 Control** | Full control of lighthouse infra | Must maintain external infrastructure |
| **Relay** | Runs unprivileged | Requires socat (or custom implant) |
| **Scalability** | Static mapping works | Must update configs for new nodes |

---

## Use Cases

- **Red team C2**: External infrastructure for implant control
- **Initial access**: Bridge to internal network from outside
- **Persistence**: Survive network changes via mesh redundancy

---

## Detections

| Indicator | Description | Detection Method |
|-----------|-------------|------------------|
| UDP/443 outbound | Nebula disguised as QUIC | Inspect for non-QUIC traffic patterns |
| Process: `nebula` | Binary running on hosts | Process monitoring, hash matching |
| Interface: `nebula0` | TUN device created | `ip link` monitoring, EDR telemetry |
| Route table entries | Routes via nebula0 | Network config monitoring |

The relay runs as an unprivileged user, which may evade some EDR that focuses on root processes. However, the socat processes and nebula binary are still visible.
