WireGuard VPN Guide
1. Overview
WireGuard provides encrypted remote acess to the internal network. Remote clients connect securely to the apliance and gain access to interna services such as DNS, Samba, and *anagement resources.

2. Configuration Files Included
File		Purpose
wg0.conf	WireGuard tunnel configuration
Note:

Private keys have been redacted.
##3. Installation

sudo apt update

sudo apt install wireguard -y
4. VPN Architecture
Tunnel interface:

wg0

Default port:


UDP 51820

Components:

- Interface
- Peer Configuration
- AllowedIPs
- Routing Rules

---

## 5. Recovery & Deployment

Copy configuration:

sudo cp wg0.conf /etc/wireguard/
Bring tunnel online:

sudo wg-quick up wg0
Enable at boot:

sudo systemctl enable wg-quick@wg0
6. verification & Troubleshooting
Verify service:

systemctl status wg-quick@wg0
View tunnel: sudo wg show


Verify listening port:


ss -ulnp | grep 51820
Verify routing:

ip route
