Observability & Monitoring Guide
1. Overview
This server provies observability using SNMPv3 and syslog. SNMP allows secure monitorng while rsyslog provides centralied logging capabilities.

Configuration Files Included
| file  	Purpose 
snmpd.conf  	SNMPv3 configuratin 
rsyslog.conf 	Syslog configration

# 3. Installation

sudo apt install snmpd rsyslog -y

4. Architecture
SNMPv3
Features:

Authentication
Privacy Encryption
Secure management
Protocols:

SHA
AES
Port:

UDP 161
Rsyslog
Provides:

Local event collection
Event forwarding
Central logging
Port:

UDP/TCP 514
## 5. Recovery & Deployment Steps sudo cp snmpd.conf /etc/snp/

sudo cp rsyslog.conf /etc/

Restart services:


sudo systemctl restart snmpd

sudo systemctl restart rsyslog
6.Verification & Troubleshooting
SNMP status:

systemctl status snmpd
SNMP test:

snmpwalk -v3
Rsyslog status:

systemctl status rsyslog

Generate test log:


logger test-message
View logs:

journalctl -f
