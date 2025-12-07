# Lab Network Diagrams

This document contains Mermaid diagrams showing Nebula traffic flows and AWS Security Group enforcement for each lab.

---

## Lab 1: External Lighthouse

### Architecture Overview

```mermaid
flowchart TB
    subgraph EXTERNAL["EXTERNAL (Internet)"]
        LH1["lighthouse1<br/>10.50.10.5<br/>UDP/443"]
        OPS["opsbox1<br/>10.50.10.6<br/>UDP/443"]
    end
    
    subgraph DMZ["PUBLIC SUBNET (10.0.1.0/24)"]
        RELAY["relay<br/>10.50.10.10<br/>UDP/8443 + socat:8444"]
    end
    
    subgraph PRIVATE["PRIVATE SUBNET (10.0.2.0/24)"]
        ISO1["isolated1<br/>10.50.10.20"]
        ISO2["isolated2<br/>10.50.10.21"]
    end
    
    subgraph SECRET["SECRET SUBNET (10.0.3.0/24)"]
        SEC1["secret1<br/>NO NEBULA<br/>192.168.100.30"]
    end
    
    LH1 <-->|"UDP/443"| OPS
    LH1 <-->|"UDP/443"| RELAY
    OPS <-->|"UDP/443"| RELAY
    
    RELAY <-->|"UDP/8443<br/>(Nebula relay)"| ISO1
    RELAY <-->|"UDP/8443<br/>(Nebula relay)"| ISO2
    RELAY <-->|"UDP/8444<br/>(socat→LH1:443)"| ISO1
    RELAY <-->|"UDP/8444<br/>(socat→LH1:443)"| ISO2
    
    ISO1 -->|"NAT<br/>192.168.100.30→10.0.3.30"| SEC1
    
    style LH1 fill:#90EE90
    style OPS fill:#90EE90
    style RELAY fill:#FFD700
    style ISO1 fill:#87CEEB
    style ISO2 fill:#87CEEB
    style SEC1 fill:#FF6B6B
```

### Security Group Enforcement (The Key Point!)

```mermaid
flowchart LR
    subgraph SG_PROOF["🔒 AWS SG PROVES NEBULA ROUTING"]
        direction TB
        
        subgraph BLOCKED["❌ AWS BLOCKS DIRECT"]
            ISO1_B["isolated1"] -.->|"❌ NO UDP allowed"| ISO2_B["isolated2"]
        end
        
        subgraph ALLOWED["✅ ONLY VIA RELAY"]
            ISO1_A["isolated1"] -->|"UDP/8443"| RELAY_A["relay"]
            RELAY_A -->|"UDP/8443"| ISO2_A["isolated2"]
        end
    end
```

**Security Group Rules:**
```
sg-isolated:
  INGRESS: UDP/8443 FROM sg-relay ONLY
  EGRESS:  UDP/8443 TO sg-relay ONLY
           UDP/8444 TO sg-relay ONLY (socat)

sg-relay:
  INGRESS: UDP/8443 FROM 10.0.2.0/24 (private subnet)
           UDP/8444 FROM 10.0.2.0/24 (socat proxy)
```

**Why this proves Nebula works:**
- isolated1 and isolated2 CANNOT send UDP directly to each other (SG blocks it)
- They CAN ping each other via Nebula (10.50.10.20 ↔ 10.50.10.21)
- Traffic MUST flow: isolated1 → relay → isolated2

---

## Lab 2: Internal/Perimeter Lighthouse

### Architecture Overview

```mermaid
flowchart TB
    subgraph EXTERNAL["EXTERNAL (Simulated Internet - 10.0.0.0/24)"]
        OPS1["opsbox1<br/>10.50.10.6<br/>WITH TUN!"]
    end
    
    subgraph DMZ["DMZ SUBNET (10.0.1.0/24)"]
        RELAY["relay<br/>10.50.10.10<br/>am_lighthouse: true<br/>am_relay: true<br/>UDP/8443"]
    end
    
    subgraph PRIVATE["PRIVATE SUBNET (10.0.2.0/24)"]
        ISO1["isolated1<br/>10.50.10.20"]
        ISO2["isolated2<br/>10.50.10.21"]
    end
    
    subgraph SECRET["SECRET SUBNET (10.0.3.0/24)"]
        SEC1["secret1<br/>NO NEBULA<br/>192.168.100.30"]
    end
    
    OPS1 <-->|"UDP/8443<br/>(via public IP)"| RELAY
    RELAY <-->|"UDP/8443<br/>DISCOVERY +<br/>RELAY"| ISO1
    RELAY <-->|"UDP/8443<br/>DISCOVERY +<br/>RELAY"| ISO2
    
    ISO1 -->|"NAT"| SEC1
    
    style OPS1 fill:#90EE90
    style RELAY fill:#FFD700
    style ISO1 fill:#87CEEB
    style ISO2 fill:#87CEEB
    style SEC1 fill:#FF6B6B
```

### Dynamic Discovery Flow

```mermaid
sequenceDiagram
    participant OPS as opsbox1 (external)
    participant RELAY as relay (lighthouse)
    participant ISO1 as isolated1
    participant ISO2 as isolated2
    
    Note over OPS,ISO2: OpsBox connects via relay's PUBLIC IP
    
    OPS->>RELAY: "Where is 10.50.10.20?"
    RELAY->>OPS: "10.50.10.20 is at 10.0.2.x:8443"
    
    OPS->>RELAY: "Connect me to 10.50.10.20"
    RELAY->>ISO1: "10.50.10.6 wants to connect"
    
    Note over OPS,ISO2: Traffic flows VIA RELAY<br/>(external can't reach internal directly)
    
    OPS->>RELAY: Encrypted packet for ISO1
    RELAY->>ISO1: Forward packet
    ISO1->>RELAY: Encrypted response
    RELAY->>OPS: Forward response
```

### Security Group Enforcement

```mermaid
flowchart LR
    subgraph SG_PROOF["🔒 AWS SG PROVES NEBULA ROUTING"]
        direction TB
        
        subgraph BLOCKED["❌ AWS BLOCKS"]
            ISO1_B["isolated1"] -.->|"❌ NO UDP"| ISO2_B["isolated2"]
            OPS_B["opsbox1"] -.->|"❌ NO direct"| ISO1_C["isolated1"]
        end
        
        subgraph ALLOWED["✅ ONLY VIA RELAY"]
            OPS_A["opsbox1"] -->|"UDP/8443"| RELAY_A["relay"]
            RELAY_A -->|"UDP/8443"| ISO1_A["isolated1"]
            RELAY_A -->|"UDP/8443"| ISO2_A["isolated2"]
        end
    end
```

**Security Group Rules:**
```
sg-isolated:
  INGRESS: UDP/8443 FROM sg-relay ONLY
  
sg-relay:
  INGRESS: UDP/8443 FROM 10.0.0.0/16 (entire VPC incl external subnet)

sg-opsbox:
  INGRESS: SSH + UDP/8443 FROM sg-relay
```

**Key difference from Lab 1:**
- OpsBox1 is EXTERNAL but connects to internal lighthouse via relay
- No socat needed - relay IS the lighthouse (direct connection)
- Nodes discover peers DYNAMICALLY (single static_host_map entry)

---

## Lab 3: Air-Gap Bridge

### Architecture Overview

```mermaid
flowchart TB
    subgraph EXTERNAL["EXTERNAL (Simulated Internet - 10.0.0.0/24)"]
        OPS["opsbox<br/>10.50.10.6<br/>WITH TUN!"]
    end
    
    subgraph DMZ["DMZ SUBNET (10.0.1.0/24)"]
        RELAY["relay<br/>10.50.10.10<br/>am_lighthouse: true<br/>am_relay: true<br/>UDP/8443"]
        MOBILE["mobile-node<br/>10.50.10.20<br/>The 'mule'"]
    end
    
    subgraph AIRGAP["PRIVATE SUBNET (10.0.2.0/24) - AIR-GAP"]
        TARGET["airgap-target<br/>NO NEBULA<br/>SSH only"]
    end
    
    OPS <-->|"UDP/8443<br/>(via public IP)"| RELAY
    RELAY <-->|"UDP/8443"| MOBILE
    
    MOBILE -->|"SSH<br/>(AWS networking)"| TARGET
    
    style OPS fill:#90EE90
    style RELAY fill:#FFD700
    style MOBILE fill:#87CEEB
    style TARGET fill:#FF6B6B
```

### Air-Gap Demo Flow

```mermaid
sequenceDiagram
    participant OPS as opsbox (EXTERNAL)
    participant RELAY as relay (lighthouse)
    participant MOBILE as mobile-node
    participant TARGET as airgap-target
    
    Note over OPS,TARGET: OpsBox is EXTERNAL - connects via relay's PUBLIC IP
    
    Note over OPS,TARGET: PHASE 1: CONNECTED
    OPS->>RELAY: Nebula traffic (via public IP)
    RELAY->>MOBILE: Forward
    MOBILE-->>OPS: Ping success ✓
    
    Note over OPS,TARGET: PHASE 2: QUEUE COMMAND
    OPS->>MOBILE: Write to /c2/pending/
    
    Note over OPS,TARGET: PHASE 3: DISCONNECT (iptables blocks UDP/8443)
    OPS-xRELAY: ❌ Nebula blocked
    RELAY-xMOBILE: ❌ UDP/8443 blocked
    
    Note over MOBILE,TARGET: PHASE 4: EXECUTE IN AIR-GAP
    MOBILE->>TARGET: SSH (AWS networking still works!)
    TARGET->>MOBILE: Secret data returned
    MOBILE->>MOBILE: Save to /c2/completed/
    
    Note over OPS,TARGET: PHASE 5: RECONNECT (iptables removed)
    OPS->>RELAY: Nebula restored
    RELAY->>MOBILE: Connection re-established
    
    Note over OPS,TARGET: PHASE 6: RETRIEVE
    OPS->>MOBILE: Fetch /c2/completed/
    MOBILE->>OPS: Secret codes returned ✓
```

### Security Group Setup

```mermaid
flowchart LR
    subgraph SG_SETUP["🔒 AWS SG Configuration"]
        direction TB
        
        subgraph NEBULA_ALLOWED["Nebula Traffic (when connected)"]
            OPS_N["opsbox<br/>(EXTERNAL)"] -->|"UDP/8443<br/>(public IP)"| RELAY_N["relay"]
            RELAY_N -->|"UDP/8443"| MOBILE_N["mobile-node"]
        end
        
        subgraph SSH_ALWAYS["SSH Always Works"]
            MOBILE_S["mobile-node"] -->|"SSH/22"| TARGET_S["airgap-target"]
        end
        
        subgraph AIRGAP_SIM["Air-Gap Simulation (iptables)"]
            MOBILE_I["mobile-node"] -.->|"❌ iptables<br/>blocks UDP/8443"| RELAY_I["relay"]
        end
    end
```

**Security Group Rules:**
```
sg-opsbox (EXTERNAL subnet):
  INGRESS: UDP/8443 FROM sg-relay
  NOTE: OpsBox connects to relay's PUBLIC IP
  
sg-relay (DMZ):
  INGRESS: UDP/8443 FROM 0.0.0.0/0 (accepts from external opsbox)

sg-mobile (DMZ):
  INGRESS: UDP/8443 FROM sg-relay
  EGRESS:  ALL (for SSH to air-gap target)

sg-airgap-target (Private):
  INGRESS: SSH/22 FROM 10.0.0.0/16 (mobile-node can reach)
           NO Nebula ports!
```

**Key insight:**
- OpsBox is EXTERNAL (simulated internet) like Lab 2
- Air-gap is simulated via iptables, not SGs
- Mobile-node can still SSH to target even when "air-gapped"
- This models a USB/physical transfer scenario

---

## Summary: SG Enforcement Across Labs

| Lab | What SGs Block | What Nebula Enables |
|-----|----------------|---------------------|
| **Lab 1** | isolated1 ↔ isolated2 direct UDP | Mesh connectivity via relay |
| **Lab 2** | isolated1 ↔ isolated2 direct UDP, external↔internal | Dynamic discovery + relay routing |
| **Lab 3** | Direct traffic to air-gap target, external↔internal | Store-and-forward via mobile node |

### The Proof Pattern

In all labs, you can verify Nebula is doing the routing:

```bash
# On isolated1, ping isolated2:
ping 10.50.10.21  # WORKS via Nebula!

# Check AWS SG - NO direct UDP allowed between isolated nodes!
# Therefore: traffic MUST be going through relay via Nebula mesh

# tcpdump on relay shows:
# isolated1 → relay → isolated2 (Nebula encrypted UDP)
```
