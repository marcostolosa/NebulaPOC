# Lab 2: Internal Lighthouse with Dynamic Discovery

**Reading Time: ~10 minutes**

Links for this lab:
- Terraform: [Link](terraform/)
- Ansible: [Link](ansible/)
- Tests: [Link](tests/)

---

## Introduction – The Why

Sometimes external beaconing isn't an option. Strict egress filtering, aggressive network monitoring, or simply wanting to reduce your external footprint. This lab demonstrates an entirely internal mesh where **no Nebula traffic ever leaves the target environment**.

The key insight is that the lighthouse runs **unprivileged** (`tun.disabled: true`) - it handles discovery and relay but creates no network interface. This means no `CAP_NET_ADMIN`, no root, just a normal user process.

The other major difference from Lab 1 is **dynamic peer discovery**. Instead of hardcoding every peer in `static_host_map`, nodes only need to know the lighthouse. They discover other peers dynamically - significantly easier to scale.

---

## Architecture

```
┌─────────────────────────────────────────────────────────────────────────┐
│                    EXTERNAL (Simulated Internet)                         │
│                                                                          │
│  ┌──────────────────────────────────────────────────────────────────┐   │
│  │  OPSBOX1 (10.50.10.6)                                             │   │
│  │  External operator workstation with TUN                           │   │
│  │  Connects to relay via PUBLIC IP                                  │   │
│  └──────────────────────────────────────────────────────────────────┘   │
└─────────────────────────────────────────────────────────────────────────┘
                                    │
                                    ▼
┌─────────────────────────────────────────────────────────────────────────┐
│                    TARGET ENVIRONMENT                                    │
│                                                                          │
│  ┌─────────────────────────────────────────────────────────────────┐    │
│  │                    DMZ / PERIMETER SUBNET                        │    │
│  │                                                                  │    │
│  │  ┌─────────────────────────────────────────────────────────┐    │    │
│  │  │  RELAY (LIGHTHOUSE + RELAY!)                             │    │    │
│  │  │  Nebula: 10.50.10.10                                     │    │    │
│  │  │                                                          │    │    │
│  │  │  am_lighthouse: true  ← DYNAMIC DISCOVERY!              │    │    │
│  │  │  am_relay: true       ← Traffic forwarding              │    │    │
│  │  │  tun.disabled: true   ← UNPRIVILEGED!                   │    │    │
│  │  └───────────────────────────┬─────────────────────────────┘    │    │
│  └──────────────────────────────┼───────────────────────────────────┘    │
│                                 │                                        │
│  ┌──────────────────────────────┼───────────────────────────────────┐    │
│  │                    PRIVATE SUBNET                                 │    │
│  │                              │                                    │    │
│  │  ┌─────────────────┐        │        ┌─────────────────┐         │    │
│  │  │  ISOLATED1      │◄───────┴───────►│  ISOLATED2      │         │    │
│  │  │  Nebula: .20    │  DYNAMIC        │  Nebula: .21    │         │    │
│  │  │  Gateway        │  DISCOVERY!     │                 │         │    │
│  │  └────────┬────────┘                 └─────────────────┘         │    │
│  │           │                                                       │    │
│  │           │ DNAT 192.168.100.30 → 10.0.3.30                      │    │
│  │           ▼                                                       │    │
│  │  ┌─────────────────────────────────────────────────────────┐     │    │
│  │  │  SECRET1 (NO Nebula)                                     │     │    │
│  │  │  AWS: 10.0.3.30  │  Via unsafe_routes: 192.168.100.30   │     │    │
│  │  └─────────────────────────────────────────────────────────┘     │    │
│  └───────────────────────────────────────────────────────────────────┘    │
│                                                                          │
│  ✓ Internal nodes have NO external Nebula traffic                       │
│  ✓ External opsbox connects to internal lighthouse via relay            │
│                                                                          │
└─────────────────────────────────────────────────────────────────────────┘
```

## Key Features

### Dynamic Peer Discovery (KEY DIFFERENCE!)

In Lab 1, isolated nodes need static_host_map entries for **every peer**:
```yaml
# Lab 1 - STATIC (many entries)
static_host_map:
  "10.50.10.5": ["relay:8444"]    # lighthouse1
  "10.50.10.6": ["relay:8443"]    # opsbox1
  "10.50.10.10": ["relay:8443"]  # relay
```

In Lab 2, isolated nodes only need **ONE entry** - the lighthouse:
```yaml
# Lab 2 - DYNAMIC (single entry!)
static_host_map:
  "10.50.10.10": ["relay:8443"]  # That's it! Peers discovered dynamically.
```

The lighthouse handles peer discovery:
1. isolated1 asks: "Where is 10.50.10.21?"
2. Lighthouse responds with isolated2's real IP
3. Direct peer-to-peer connection established

### Unprivileged Lighthouse

The relay runs as an **unprivileged user** (no root!):
- `am_lighthouse: true` - handles discovery
- `am_relay: true` - forwards traffic
- `tun.disabled: true` - no TUN interface needed

This demonstrates that a lighthouse doesn't need elevated privileges!

### Privilege Levels

| Node | Privilege | Why |
|------|-----------|-----|
| opsbox1 | Root | External operator, needs TUN for mesh access |
| relay | **Unprivileged** | Lighthouse + relay, no TUN |
| isolated1/2 | Root | Needs TUN for routing |

### Relay Routing Enforcement (Security Groups)

Traffic between isolated nodes is **enforced** to go through the relay via AWS Security Groups:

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

**Verified via tcpdump:** When isolated1 pings isolated2, traffic goes:
```
isolated1 → relay-lighthouse → isolated2   (NOT direct isolated1 → isolated2)
```

Even though both isolated nodes are in the same VPC, Nebula traffic between them MUST traverse the relay due to security group rules.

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
| opsbox1 | 10.50.10.6 | Operator workstation |
| relay | 10.50.10.10 | Lighthouse + Relay |
| isolated1 | 10.50.10.20 | Implant + gateway |
| isolated2 | 10.50.10.21 | Implant |
| secret1 | 192.168.100.30 | Via unsafe_routes (see note below) |

### Note: unsafe_routes NAT (AWS Lab Limitation)

Same as Lab 1 - `secret1` has AWS IP `10.0.3.30` but is exposed as `192.168.100.30`. NAT on isolated1 translates between them. **In real-world scenarios with actual 192.168.x.x targets, no NAT would be needed.**

## Testing

The test suite verifies:
1. Relay-lighthouse running (unprivileged)
2. Relay has NO TUN (unprivileged mode)
3. **Dynamic peer discovery** - single static_host_map entry
4. Mesh connectivity via dynamically-discovered peers
5. Secret1 accessible via unsafe_routes
6. Configuration comparison with Lab 1

## Lab 1 vs Lab 2 Comparison

| Feature | Lab 1 (External) | Lab 2 (Internal) |
|---------|------------------|------------------|
| Lighthouse Location | External internet | Internal DMZ |
| Discovery Method | Static mapping | **Dynamic via lighthouse** |
| static_host_map entries | Multiple (all peers) | **Single (just lighthouse)** |
| External Nebula Traffic | Yes (via socat) | **None** |
| Operator Access | OpsBox1 via external mesh | **OpsBox1 via internal mesh** |
| Lighthouse Privilege | Root | **Unprivileged** |
| Scalability | Update all configs | Just add new cert |

## Pros & Cons

| Aspect | Pro | Con |
|--------|-----|-----|
| **Stealth** | No external beacon | Internal traffic still visible |
| **Scalability** | Add nodes without config changes | Must deploy lighthouse internally |
| **Privilege** | Lighthouse runs unprivileged | Still need root for TUN nodes |
| **Discovery** | Dynamic = simpler configs | Single point of failure |

## Use Cases

- **Post-exploitation persistence**: Internal mesh after initial access
- **Strict egress environments**: When external beaconing is blocked
- **Air-gapped networks**: Internal-only communication
- **Scalable implant networks**: Easy to add new nodes

---

## Detections

| Indicator | Description | Detection Method |
|-----------|-------------|------------------|
| UDP/8443 internal | Nebula traffic between hosts | NetFlow, internal IDS |
| Process: `nebula` | Binary running as unprivileged user | Process monitoring |
| Interface: `nebula0` | TUN device on isolated nodes | `ip link` monitoring |
| User systemd services | Lighthouse running via `--user` | `systemctl --user` inspection |

### OPSEC Considerations

All Nebula discovery and mesh traffic stays within the VPC. However:
- Internal network monitoring can still detect UDP traffic
- The `nebula0` interface is visible in routing tables
- Process listing shows nebula binary running

### Routing Table Visibility
Isolated nodes create a `nebula0` interface visible via:
```bash
ip link show nebula0
ip route | grep nebula
```

Consider this when assessing detection risk.
