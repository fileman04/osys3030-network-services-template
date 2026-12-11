#!/usr/bin/env bash
# ==============================================================================
# Script Name : verify_appliance.sh (also available as verify_applicance.sh)
# Description : Post-deployment verification and compliance audit script for
#               an Ubuntu Server 24.04 LTS Network Appliance.
# Audits      : - OpenSSH Hardening (Port 2222, effective runtime config, permissions)
#               - BIND9 DNS Server (Syntax, zone integrity, live query tests)
#               - Kea DHCPv4 Server (Syntax, socket/port 67, interface bindings)
#               - IPv4 Forwarding (Active kernel state & persistent sysctl)
#               - UFW Firewall & NAT Masquerade (Active iptables rules, open ports)
#               - Nginx Web Service (service, syntax, ports, vhosts, content)
#               - Storage/Samba/SSSD (LVM mounts, smb.conf, smbd, LDAP/SSSD)
#               - Observability (rsyslog UDP/TCP 514, snmpd UDP 161)
#               - WireGuard VPN (wg-quick@wg0, wg0.conf, UDP 51820)
#               - Configuration File Ownership & Permission Compliance
# OS Target   : Ubuntu Server 24.04 LTS (Noble Numbat)
# Author      : Senior Linux DevOps Engineer
# ==============================================================================

# ------------------------------------------------------------------------------
# 1. STRICT SHELL EXECUTION & TRAP HANDLING
# ------------------------------------------------------------------------------
# In verification mode, we use -u (unbound vars) and -o pipefail, but handle
# individual test exit codes manually to produce a full test summary.
set -uo pipefail

# ------------------------------------------------------------------------------
# 2. LOGGING UTILITIES & COLOR PALETTE
# ------------------------------------------------------------------------------
readonly COLOR_RESET="\033[0m"
readonly COLOR_PASS="\033[0;32m"   # Green
readonly COLOR_FAIL="\033[0;31m"   # Red
readonly COLOR_WARN="\033[1;33m"   # Yellow
readonly COLOR_INFO="\033[0;36m"   # Cyan
readonly COLOR_TITLE="\033[1;35m"  # Magenta Bold
readonly COLOR_BOLD="\033[1m"      # Bold

# Counters for final test scorecard
TOTAL_TESTS=0
PASSED_TESTS=0
FAILED_TESTS=0
WARNING_TESTS=0

log_section() {
    echo ""
    echo -e "${COLOR_TITLE}======================================================================${COLOR_RESET}"
    echo -e "${COLOR_TITLE}  $*${COLOR_RESET}"
    echo -e "${COLOR_TITLE}======================================================================${COLOR_RESET}"
}

check_pass() {
    local msg="$1"
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    PASSED_TESTS=$((PASSED_TESTS + 1))
    echo -e "  [ ${COLOR_PASS}PASS${COLOR_RESET} ] ${msg}"
}

check_fail() {
    local msg="$1"
    local details="${2:-}"
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    FAILED_TESTS=$((FAILED_TESTS + 1))
    echo -e "  [ ${COLOR_FAIL}FAIL${COLOR_RESET} ] ${COLOR_FAIL}${msg}${COLOR_RESET}"
    if [[ -n "${details}" ]]; then
        echo -e "         ${COLOR_WARN}↳ Details: ${details}${COLOR_RESET}"
    fi
}

check_warn() {
    local msg="$1"
    local details="${2:-}"
    TOTAL_TESTS=$((TOTAL_TESTS + 1))
    WARNING_TESTS=$((WARNING_TESTS + 1))
    echo -e "  [ ${COLOR_WARN}WARN${COLOR_RESET} ] ${COLOR_WARN}${msg}${COLOR_RESET}"
    if [[ -n "${details}" ]]; then
        echo -e "         ${COLOR_INFO}↳ Note: ${details}${COLOR_RESET}"
    fi
}

# ------------------------------------------------------------------------------
# 3. ROOT PRIVILEGE CHECK
# ------------------------------------------------------------------------------
if [[ "${EUID}" -ne 0 ]]; then
    echo -e "${COLOR_FAIL}[ERROR] This verification script requires root privileges to inspect"
    echo -e "        sockets, firewall rules, and restricted configuration files.${COLOR_RESET}"
    echo -e "Please execute with sudo: ${COLOR_BOLD}sudo $0${COLOR_RESET}"
    exit 1
fi

echo -e "${COLOR_TITLE}"
echo "======================================================================"
echo "    UBUNTU SERVER 24.04 LTS NETWORK APPLIANCE VERIFICATION AUDIT     "
echo "======================================================================"
echo -e "${COLOR_RESET}"
echo "Audit started at: $(date '+%Y-%m-%d %H:%M:%S %Z')"
echo "Host: $(hostname -f 2>/dev/null || hostname) | Kernel: $(uname -r)"

# Expected Network / Service Configuration (match deployed repo configs)
readonly WAN_IF="ens18"
readonly LAN_IF="ens19"
readonly LAN_SUBNET="172.168.0.0/24"
readonly LAN_GATEWAY_IP="172.168.0.250"
readonly LAN_DNS_IP="172.168.0.250"
readonly DHCP_POOL_START="172.168.0.100"
readonly DHCP_POOL_END="172.168.0.200"
readonly SSH_PORT="2222"
readonly DNS_ZONE="innovate.lab"
readonly DNS_ZONE_FILE="/etc/bind/db.innovate.lab"
readonly DNS_NS1_IP="10.20.0.38"
readonly DNS_WWW_IP="10.20.0.38"
readonly DNS_WILDCARD_IP="10.10.10.50"

# ------------------------------------------------------------------------------
# SECTION 1: SYSTEM ENVIRONMENT & INTERFACES
# ------------------------------------------------------------------------------
log_section "Section 1: Host Environment & Network Interfaces"

# 1.1 OS Release Verification
if grep -q "Ubuntu 24.04" /etc/os-release 2>/dev/null; then
    check_pass "Operating System verified: Ubuntu 24.04 LTS."
else
    check_warn "Host is not Ubuntu 24.04 LTS" "$(grep PRETTY_NAME /etc/os-release 2>/dev/null || echo 'Unknown')"
fi

# 1.2 WAN Interface Check (ens18)
if ip link show "${WAN_IF}" >/dev/null 2>&1; then
    WAN_STATE="$(ip -br link show "${WAN_IF}" | awk '{print $2}')"
    WAN_IP="$(ip -br addr show "${WAN_IF}" 2>/dev/null | awk '{print $3}' | tr '\n' ' ')"
    check_pass "WAN Interface '${WAN_IF}' detected (State: ${WAN_STATE}, IP: ${WAN_IP:-None})."
else
    check_fail "WAN Interface '${WAN_IF}' does not exist on this host."
fi

# 1.3 LAN Interface Check (ens19)
if ip link show "${LAN_IF}" >/dev/null 2>&1; then
    LAN_STATE="$(ip -br link show "${LAN_IF}" | awk '{print $2}')"
    LAN_IP="$(ip -br addr show "${LAN_IF}" 2>/dev/null | awk '{print $3}' | tr '\n' ' ')"
    check_pass "LAN Interface '${LAN_IF}' detected (State: ${LAN_STATE}, IP: ${LAN_IP:-None})."
    if echo " ${LAN_IP} " | grep -q " ${LAN_GATEWAY_IP}/24 "; then
        check_pass "LAN interface has expected address ${LAN_GATEWAY_IP}/24."
    else
        check_warn "LAN interface does not show ${LAN_GATEWAY_IP}/24." "Observed: ${LAN_IP:-None}"
    fi
else
    check_fail "LAN Interface '${LAN_IF}' does not exist on this host."
fi

# ------------------------------------------------------------------------------
# SECTION 2: OPENSSH HARDENING AUDIT
# ------------------------------------------------------------------------------
log_section "Section 2: OpenSSH Hardening & Listening State"

# 2.1 Service / Socket Status
if systemctl is-active --quiet ssh.socket; then
    check_pass "OpenSSH systemd socket activation ('ssh.socket') is ACTIVE."
elif systemctl is-active --quiet ssh.service; then
    check_pass "OpenSSH daemon service ('ssh.service') is ACTIVE."
else
    check_fail "Neither ssh.socket nor ssh.service is currently running!"
fi

# 2.2 Listening Port Verification (Port 2222)
if ss -tulpn | grep -qE ":${SSH_PORT}\s"; then
    check_pass "OpenSSH is listening on hardened port TCP/${SSH_PORT}."
else
    check_fail "OpenSSH is NOT listening on port TCP/${SSH_PORT}." "$(ss -tulpn | grep ssh || echo 'No SSH socket bound')"
fi

# 2.3 Verify Legacy Port 22 is NOT active
if ss -tulpn | grep -qE ":22\s"; then
    check_warn "Legacy Port TCP/22 is still active. Ensure default port 22 is decommissioned."
else
    check_pass "Standard Port TCP/22 is closed."
fi

# 2.4 Configuration Syntax Test
if /usr/sbin/sshd -t -f /etc/ssh/sshd_config 2>/dev/null; then
    check_pass "/etc/ssh/sshd_config passes syntax validation (sshd -t)."
else
    check_fail "/etc/ssh/sshd_config syntax test failed!" "$(/usr/sbin/sshd -t -f /etc/ssh/sshd_config 2>&1)"
fi

# 2.5 Effective Runtime Security Parameter Audit (sshd -T)
# Tests the actual compiled runtime settings to catch any drop-in overrides
SSHD_RUNTIME_OPTS="$(/usr/sbin/sshd -T 2>/dev/null || true)"

if echo "${SSHD_RUNTIME_OPTS}" | grep -qi "^port ${SSH_PORT}\($\|[[:space:]]\)"; then
    check_pass "Effective SSH Port is ${SSH_PORT}."
else
    check_fail "Effective SSH Port is not ${SSH_PORT}!" "$(echo "${SSHD_RUNTIME_OPTS}" | grep -i '^port ' || echo 'Unset')"
fi

if echo "${SSHD_RUNTIME_OPTS}" | grep -qi "^permitrootlogin no"; then
    check_pass "PermitRootLogin is effectively set to 'no'."
else
    check_fail "PermitRootLogin is NOT disabled!" "$(echo "${SSHD_RUNTIME_OPTS}" | grep -i '^permitrootlogin ' || echo 'Unset')"
fi

if echo "${SSHD_RUNTIME_OPTS}" | grep -qi "^passwordauthentication no"; then
    check_pass "PasswordAuthentication is effectively set to 'no'."
else
    check_fail "PasswordAuthentication is NOT disabled!" "$(echo "${SSHD_RUNTIME_OPTS}" | grep -i '^passwordauthentication ' || echo 'Unset')"
fi

if echo "${SSHD_RUNTIME_OPTS}" | grep -qi "^kbdinteractiveauthentication no"; then
    check_pass "KbdInteractiveAuthentication is effectively set to 'no'."
else
    check_fail "KbdInteractiveAuthentication is NOT disabled!" "$(echo "${SSHD_RUNTIME_OPTS}" | grep -i '^kbdinteractiveauthentication ' || echo 'Unset')"
fi

if echo "${SSHD_RUNTIME_OPTS}" | grep -qi "^addressfamily inet$"; then
    check_pass "AddressFamily is effectively set to 'inet' (IPv4-only)."
else
    check_warn "AddressFamily is not explicitly 'inet'." "$(echo "${SSHD_RUNTIME_OPTS}" | grep -i '^addressfamily ' || echo 'Unset')"
fi

# 2.6 Conflicting Ubuntu 24.04 drop-ins
if compgen -G "/etc/ssh/sshd_config.d/*.conf" > /dev/null; then
    ACTIVE_DROPS="$(ls -1 /etc/ssh/sshd_config.d/*.conf 2>/dev/null || true)"
    check_warn "Active sshd_config.d drop-in(s) detected; these can override hardened settings." "${ACTIVE_DROPS}"
else
    check_pass "No active /etc/ssh/sshd_config.d/*.conf drop-ins detected."
fi

# ------------------------------------------------------------------------------
# SECTION 3: BIND9 DNS SERVER AUDIT & LIVE QUERY TESTS
# ------------------------------------------------------------------------------
log_section "Section 3: BIND9 DNS Server & Query Validation"

# 3.1 Service Status
if systemctl is-active --quiet named || systemctl is-active --quiet bind9; then
    check_pass "BIND9 service ('named') is ACTIVE."
else
    check_fail "BIND9 service is NOT active!"
fi

# 3.2 Listening Ports (53 TCP & UDP)
if ss -ulpn | grep -qE ":53\s"; then
    check_pass "BIND9 is listening on UDP port 53."
else
    check_fail "BIND9 is NOT listening on UDP port 53."
fi

if ss -tlpn | grep -qE ":53\s"; then
    check_pass "BIND9 is listening on TCP port 53."
else
    check_fail "BIND9 is NOT listening on TCP port 53."
fi

# 3.3 Configuration File Syntax Validation
if named-checkconf /etc/bind/named.conf 2>/dev/null; then
    check_pass "BIND9 configuration syntax validation passed (named-checkconf)."
else
    check_fail "named-checkconf reported syntax errors!" "$(named-checkconf /etc/bind/named.conf 2>&1)"
fi

# 3.4 Zone declaration / file checks
if [[ -f /etc/bind/named.conf.local ]] && grep -q "zone \"${DNS_ZONE}\"" /etc/bind/named.conf.local; then
    check_pass "named.conf.local declares zone '${DNS_ZONE}'."
else
    check_fail "named.conf.local does not declare zone '${DNS_ZONE}'."
fi

if [[ -f /etc/bind/named.conf.local ]] && grep -q "${DNS_ZONE_FILE}" /etc/bind/named.conf.local; then
    check_pass "named.conf.local references zone file '${DNS_ZONE_FILE}'."
else
    check_warn "named.conf.local does not reference '${DNS_ZONE_FILE}'." "Verify the configured zone file path."
fi

if [[ -f /etc/bind/named.conf.options ]] && grep -q "1.1.1.1" /etc/bind/named.conf.options && grep -q "10.20.0.1" /etc/bind/named.conf.options; then
    check_pass "named.conf.options contains expected forwarders (1.1.1.1, 10.20.0.1)."
else
    check_warn "named.conf.options forwarders do not match expected values." "$(grep -E 'forwarders|1\.1\.1\.1|10\.20\.0\.1' /etc/bind/named.conf.options 2>/dev/null || echo 'Not found')"
fi

# 3.5 Zone File Syntax Validation
if [[ -f "${DNS_ZONE_FILE}" ]]; then
    if named-checkzone "${DNS_ZONE}" "${DNS_ZONE_FILE}" >/dev/null 2>&1; then
        ZONE_SERIAL="$(named-checkzone "${DNS_ZONE}" "${DNS_ZONE_FILE}" 2>/dev/null | grep -i "serial" || echo "OK")"
        check_pass "Zone '${DNS_ZONE}' is valid (${ZONE_SERIAL})."
    else
        check_fail "named-checkzone failed for zone '${DNS_ZONE}'!" "$(named-checkzone "${DNS_ZONE}" "${DNS_ZONE_FILE}" 2>&1)"
    fi
else
    check_fail "Zone file ${DNS_ZONE_FILE} does not exist."
fi

# 3.6 Functional DNS Query Resolution Tests
if command -v dig >/dev/null 2>&1; then
    # Query ns1.innovate.lab
    NS1_RES="$(dig @127.0.0.1 -p 53 "ns1.${DNS_ZONE}" +short +time=2 +tries=1 2>/dev/null || true)"
    if [[ "${NS1_RES}" == "${DNS_NS1_IP}" ]]; then
        check_pass "DNS Query: ns1.${DNS_ZONE} -> ${NS1_RES} (Authoritative match)."
    else
        check_fail "DNS Query: ns1.${DNS_ZONE} returned '${NS1_RES}', expected '${DNS_NS1_IP}'."
    fi

    # Query www.innovate.lab
    WWW_RES="$(dig @127.0.0.1 -p 53 "www.${DNS_ZONE}" +short +time=2 +tries=1 2>/dev/null || true)"
    if [[ "${WWW_RES}" == "${DNS_WWW_IP}" ]]; then
        check_pass "DNS Query: www.${DNS_ZONE} -> ${WWW_RES} (A record match)."
    else
        check_fail "DNS Query: www.${DNS_ZONE} returned '${WWW_RES}', expected '${DNS_WWW_IP}'."
    fi

    # Query api.innovate.lab
    API_RES="$(dig @127.0.0.1 -p 53 "api.${DNS_ZONE}" +short +time=2 +tries=1 2>/dev/null || true)"
    if [[ "${API_RES}" == "10.20.0.38" ]]; then
        check_pass "DNS Query: api.${DNS_ZONE} -> ${API_RES} (A record match)."
    else
        check_fail "DNS Query: api.${DNS_ZONE} returned '${API_RES}', expected '10.20.0.38'."
    fi

    # Query resolver.innovate.lab (CNAME -> ns1)
    RESOLVER_RES="$(dig @127.0.0.1 -p 53 "resolver.${DNS_ZONE}" +short +time=2 +tries=1 2>/dev/null | tail -n1 || true)"
    if [[ "${RESOLVER_RES}" == "${DNS_NS1_IP}" ]]; then
        check_pass "DNS Query: resolver.${DNS_ZONE} (CNAME) -> ${RESOLVER_RES}."
    else
        check_fail "DNS Query: resolver.${DNS_ZONE} returned '${RESOLVER_RES}', expected '${DNS_NS1_IP}'."
    fi

    # Query wildcard (*.innovate.lab -> 10.10.10.50)
    WILD_RES="$(dig @127.0.0.1 -p 53 "test99.${DNS_ZONE}" +short +time=2 +tries=1 2>/dev/null || true)"
    if [[ "${WILD_RES}" == "${DNS_WILDCARD_IP}" ]]; then
        check_pass "DNS Query: Wildcard test99.${DNS_ZONE} -> ${WILD_RES} (Wildcard match)."
    else
        check_fail "DNS Query: Wildcard test99.${DNS_ZONE} returned '${WILD_RES}', expected '${DNS_WILDCARD_IP}'."
    fi
else
    check_warn "'dig' tool not found. Install bind9-dnsutils for live DNS resolution testing."
fi

# ------------------------------------------------------------------------------
# SECTION 4: KEA DHCPv4 SERVER AUDIT
# ------------------------------------------------------------------------------
log_section "Section 4: Kea DHCPv4 Server & Lease Subnet Configuration"

# 4.1 Service Status
if systemctl is-active --quiet kea-dhcp4-server; then
    check_pass "Kea DHCPv4 service ('kea-dhcp4-server') is ACTIVE."
else
    check_fail "Kea DHCPv4 service is NOT active!" "$(systemctl status kea-dhcp4-server --no-pager -l 2>&1 | tail -n 5)"
fi

# 4.2 Configuration Syntax Test (kea-dhcp4 -t)
if command -v kea-dhcp4 >/dev/null 2>&1; then
    KEA_TEST_USER="root"
    if id _kea >/dev/null 2>&1; then
        KEA_TEST_USER="_kea"
    elif id kea >/dev/null 2>&1; then
        KEA_TEST_USER="kea"
    fi
    if sudo -u "${KEA_TEST_USER}" kea-dhcp4 -t /etc/kea/kea-dhcp4.conf >/dev/null 2>&1; then
        check_pass "Kea configuration syntax validation passed (kea-dhcp4 -t as ${KEA_TEST_USER})."
    else
        check_fail "kea-dhcp4 -t detected configuration errors!" "$(sudo -u "${KEA_TEST_USER}" kea-dhcp4 -t /etc/kea/kea-dhcp4.conf 2>&1 | tail -n 20)"
    fi
else
    check_warn "kea-dhcp4 binary not found in PATH."
fi

# 4.3 DHCP Socket / Process Binding
# Kea typically listens on raw sockets or UDP port 67
if ss -ulpn | grep -qE ":67\s" || pgrep -f "kea-dhcp4" >/dev/null 2>&1; then
    check_pass "Kea DHCPv4 process is running and bound to DHCP socket."
else
    check_fail "No active Kea DHCPv4 process or UDP:67 socket found."
fi

# 4.4 Config File Parameter Integrity Checks
if [[ -f /etc/kea/kea-dhcp4.conf ]]; then
    if grep -q "\"${LAN_IF}\"" /etc/kea/kea-dhcp4.conf; then
        check_pass "Kea is configured to listen on interface '${LAN_IF}'."
    else
        check_fail "Kea configuration does not reference interface '${LAN_IF}'."
    fi

    if grep -q "\"${LAN_SUBNET}\"" /etc/kea/kea-dhcp4.conf; then
        check_pass "Kea declares the correct subnet '${LAN_SUBNET}'."
    else
        check_fail "Subnet '${LAN_SUBNET}' not found in /etc/kea/kea-dhcp4.conf."
    fi

    if grep -Eq "\"pool\"[[:space:]]*:[[:space:]]*\"${DHCP_POOL_START}[[:space:]]*-[[:space:]]*${DHCP_POOL_END}\"" /etc/kea/kea-dhcp4.conf; then
        check_pass "Kea defines the correct pool (${DHCP_POOL_START} - ${DHCP_POOL_END})."
    else
        check_fail "Pool '${DHCP_POOL_START} - ${DHCP_POOL_END}' not found in /etc/kea/kea-dhcp4.conf."
    fi

    # Subnet-scoped router option (option 3)
    if awk '/"subnet4"[[:space:]]*:/,0' /etc/kea/kea-dhcp4.conf | grep -q "\"data\"[[:space:]]*:[[:space:]]*\"${LAN_GATEWAY_IP}\""; then
        check_pass "Kea subnet options include router/gateway ${LAN_GATEWAY_IP}."
    else
        check_fail "Kea subnet options do not include expected router/gateway ${LAN_GATEWAY_IP}."
    fi

    # Subnet-scoped DNS option should point to local DNS
    if awk '/"subnet4"[[:space:]]*:/,0' /etc/kea/kea-dhcp4.conf | grep -q "\"name\"[[:space:]]*:[[:space:]]*\"domain-name-servers\"" && \
       awk '/"subnet4"[[:space:]]*:/,0' /etc/kea/kea-dhcp4.conf | grep -q "\"data\"[[:space:]]*:[[:space:]]*\"${LAN_DNS_IP}\""; then
        check_pass "Kea subnet options include DNS server ${LAN_DNS_IP}."
    else
        check_fail "Kea subnet options do not include expected DNS server ${LAN_DNS_IP}."
    fi

    # Detect common template leftovers that conflict with the intended design
    if grep -q "\"172.16.0.250" /etc/kea/kea-dhcp4.conf; then
        check_warn "Kea config contains '172.16.0.250' (possible typo/template leftover)." "Expected LAN DNS is ${LAN_DNS_IP}; remove or correct conflicting global option-data."
    fi

    if grep -q "\"data\"[[:space:]]*:[[:space:]]*\"example.org\"" /etc/kea/kea-dhcp4.conf; then
        check_warn "Kea config contains global domain-name 'example.org'." "If unintended, replace with your lab domain or remove the global option."
    fi

    if [[ -f /var/lib/kea/kea-leases4.csv ]]; then
        check_pass "Kea lease file exists (/var/lib/kea/kea-leases4.csv)."
    else
        check_warn "Kea lease file not found yet (/var/lib/kea/kea-leases4.csv)." "This is normal before the first lease is issued."
    fi
fi

# ------------------------------------------------------------------------------
# SECTION 5: KERNEL IPV4 PACKET FORWARDING
# ------------------------------------------------------------------------------
log_section "Section 5: Kernel IPv4 Packet Forwarding State"

# 5.1 Active Kernel Forwarding State
ACTIVE_FORWARD="$(cat /proc/sys/net/ipv4/ip_forward 2>/dev/null || echo "0")"
if [[ "${ACTIVE_FORWARD}" -eq 1 ]]; then
    check_pass "Active kernel IPv4 forwarding is ENABLED (/proc/sys/net/ipv4/ip_forward = 1)."
else
    check_fail "Active kernel IPv4 forwarding is DISABLED! Current value: ${ACTIVE_FORWARD}."
fi

# 5.2 Runtime sysctl view
SYSCTL_FORWARD_VALUE="$(sysctl -n net.ipv4.ip_forward 2>/dev/null || echo "unknown")"
if [[ "${SYSCTL_FORWARD_VALUE}" == "1" ]]; then
    check_pass "sysctl reports net.ipv4.ip_forward=1."
else
    check_fail "sysctl reports net.ipv4.ip_forward=${SYSCTL_FORWARD_VALUE}."
fi

# 5.3 Persistent Sysctl Configuration
SYSCTL_CONF_FOUND=0
if [[ -f /etc/sysctl.d/99-ipforward.conf ]] && grep -q "net.ipv4.ip_forward[[:space:]]*=[[:space:]]*1" /etc/sysctl.d/99-ipforward.conf; then
    SYSCTL_CONF_FOUND=1
elif grep -qE "^[[:space:]]*net\.ipv4\.ip_forward[[:space:]]*=[[:space:]]*1" /etc/sysctl.conf 2>/dev/null; then
    SYSCTL_CONF_FOUND=1
fi

if [[ "${SYSCTL_CONF_FOUND}" -eq 1 ]]; then
    check_pass "Persistent sysctl configuration for IPv4 forwarding is present."
else
    check_fail "Persistent sysctl configuration for net.ipv4.ip_forward=1 was not found!"
fi

# 5.4 UFW Internal Sysctl Setting
if [[ -f /etc/ufw/sysctl.conf ]] && grep -qE "^[[:space:]]*net/ipv4/ip_forward=1" /etc/ufw/sysctl.conf; then
    check_pass "/etc/ufw/sysctl.conf has 'net/ipv4/ip_forward=1' enabled."
else
    check_warn "net/ipv4/ip_forward=1 is commented out or missing in /etc/ufw/sysctl.conf."
fi

# ------------------------------------------------------------------------------
# SECTION 6: UFW FIREWALL & NAT MASQUERADING AUDIT
# ------------------------------------------------------------------------------
log_section "Section 6: UFW Firewall & NAT Masquerade Verification"

# 6.1 UFW Service State
UFW_STATUS="$(ufw status 2>/dev/null || true)"
if echo "${UFW_STATUS}" | grep -qw "active"; then
    check_pass "UFW firewall service is ACTIVE."
else
    check_fail "UFW firewall is INACTIVE or disabled!" "${UFW_STATUS}"
fi

# 6.2 Default policies
if echo "${UFW_STATUS}" | grep -q "deny (incoming)"; then
    check_pass "UFW default incoming policy is deny."
else
    check_fail "UFW default incoming policy is not deny." "$(echo "${UFW_STATUS}" | head -n 5)"
fi

if echo "${UFW_STATUS}" | grep -q "allow (outgoing)"; then
    check_pass "UFW default outgoing policy is allow."
else
    check_warn "UFW default outgoing policy is not allow." "$(echo "${UFW_STATUS}" | head -n 5)"
fi

# 6.3 Default Forward Policy
if grep -q '^DEFAULT_FORWARD_POLICY="ACCEPT"' /etc/default/ufw 2>/dev/null; then
    check_pass "UFW DEFAULT_FORWARD_POLICY is set to 'ACCEPT' for packet routing."
else
    CURRENT_FWD="$(grep '^DEFAULT_FORWARD_POLICY=' /etc/default/ufw 2>/dev/null || echo 'Not found')"
    check_fail "UFW forward policy is not ACCEPT (${CURRENT_FWD}). NAT traffic will be dropped!"
fi

# 6.4 Required Port Rules Check in UFW
UFW_RULES="${UFW_STATUS}"

# Port 2222/tcp
if echo "${UFW_RULES}" | grep -qE "(^|[[:space:]])${SSH_PORT}/tcp([[:space:]].*)?ALLOW"; then
    check_pass "UFW rule present: ALLOW TCP/${SSH_PORT} (Hardened SSH)."
else
    check_fail "Missing UFW allow rule for port TCP/${SSH_PORT}! Administrative lockout risk."
fi

# Port 53
if echo "${UFW_RULES}" | grep -qE "(^|[[:space:]])53([[:space:]]|/tcp|/udp).*ALLOW"; then
    check_pass "UFW rule present: ALLOW port 53 (BIND9 DNS)."
else
    check_fail "Missing UFW allow rule for port 53 (DNS)."
fi

# Port 67/udp
if echo "${UFW_RULES}" | grep -qE "(^|[[:space:]])67/udp([[:space:]].*)?ALLOW"; then
    check_pass "UFW rule present: ALLOW UDP/67 (Kea DHCPv4)."
else
    check_fail "Missing UFW allow rule for UDP/67 (DHCP)."
fi

# 6.5 before.rules NAT block (file-level)
if [[ -f /etc/ufw/before.rules ]] && \
   grep -q "^\*nat" /etc/ufw/before.rules && \
   grep -qE "POSTROUTING[[:space:]]+-s[[:space:]]+172\.168\.0\.0/24[[:space:]]+-o[[:space:]]+${WAN_IF}[[:space:]]+-j[[:space:]]+MASQUERADE" /etc/ufw/before.rules; then
    check_pass "/etc/ufw/before.rules contains the expected NAT MASQUERADE rule."
else
    check_fail "/etc/ufw/before.rules is missing the expected NAT MASQUERADE rule."
fi

# 6.6 Active IPTables NAT Masquerade Rule
NAT_RULES="$(iptables -t nat -L POSTROUTING -n -v 2>/dev/null || true)"
if echo "${NAT_RULES}" | grep -qE "MASQUERADE.*${WAN_IF}.*172\.168\.0\.0/24" || \
   echo "${NAT_RULES}" | grep -E "MASQUERADE" | grep -q "172.168.0.0/24"; then
    check_pass "Active iptables NAT MASQUERADE rule confirmed in POSTROUTING chain:"
    echo "         ↳ $(echo "${NAT_RULES}" | grep -E "MASQUERADE.*172\.168\.0\.0/24" | head -n 1)"
else
    check_fail "No active NAT MASQUERADE rule found in POSTROUTING chain for ${LAN_SUBNET} -> ${WAN_IF}!"
fi

# ------------------------------------------------------------------------------
# SECTION 7: FILE OWNERSHIP & PERMISSION COMPLIANCE
# ------------------------------------------------------------------------------
log_section "Section 7: File Ownership & Permissions Compliance"

audit_permission() {
    local path="$1"
    local expected_owner="$2"
    local expected_group="$3"
    local max_mode="$4"

    if [[ ! -e "${path}" ]]; then
        check_fail "Expected file '${path}' does not exist!"
        return
    fi

    local actual_owner
    local actual_group
    local actual_mode
    actual_owner="$(stat -c '%U' "${path}")"
    actual_group="$(stat -c '%G' "${path}")"
    actual_mode="$(stat -c '%a' "${path}")"

    local ok=1
    local details=""

    if [[ "${expected_owner}" != "*" && "${actual_owner}" != "${expected_owner}" ]]; then
        ok=0
        details="Owner is '${actual_owner}', expected '${expected_owner}'. "
    fi

    if [[ "${expected_group}" != "*" && "${actual_group}" != "${expected_group}" ]]; then
        ok=0
        details+="Group is '${actual_group}', expected '${expected_group}'. "
    fi

    # Check that permissions are not broader than max_mode
    if [[ "${actual_mode}" -gt "${max_mode}" ]]; then
        ok=0
        details+="Mode is '${actual_mode}', expected <= '${max_mode}'."
    fi

    if [[ "${ok}" -eq 1 ]]; then
        check_pass "Security permissions compliant: ${path} [${actual_owner}:${actual_group} ${actual_mode}]"
    else
        check_fail "Security permissions violation on ${path}!" "${details}"
    fi
}

audit_permission "/etc/ssh/sshd_config" "root" "root" "600"
audit_permission "/etc/bind/named.conf.options" "root" "*" "644"
audit_permission "/etc/bind/named.conf.local" "root" "*" "644"
audit_permission "${DNS_ZONE_FILE}" "root" "*" "644"
audit_permission "/etc/kea/kea-dhcp4.conf" "*" "*" "640"
audit_permission "/etc/ufw/before.rules" "root" "root" "640"

# ------------------------------------------------------------------------------
# SECTION 8: NGINX WEB SERVICE AUDIT
# ------------------------------------------------------------------------------
log_section "Section 8: Nginx Web Service & Virtual Host Validation"

# 8.1 Service Status
if systemctl is-active --quiet nginx; then
    check_pass "Nginx service ('nginx') is ACTIVE."
else
    check_fail "Nginx service is NOT active!" "$(systemctl status nginx --no-pager -l 2>&1 | tail -n 5)"
fi

# 8.2 Configuration Syntax
if command -v nginx >/dev/null 2>&1; then
    if nginx -t >/dev/null 2>&1; then
        check_pass "Nginx configuration syntax validation passed (nginx -t)."
    else
        check_fail "Nginx configuration test failed!" "$(nginx -t 2>&1 | tail -n 10)"
    fi
else
    check_warn "nginx binary not found in PATH."
fi

# 8.3 Listening Ports
if ss -tlpn | grep -qE ":80\s"; then
    check_pass "Nginx is listening on TCP port 80 (HTTP)."
else
    check_fail "Nginx is NOT listening on TCP port 80."
fi

if ss -tlpn | grep -qE ":8080\s"; then
    check_pass "Nginx is listening on TCP port 8080 (app.innovate.lab)."
else
    check_warn "Nginx is NOT listening on TCP port 8080." "Expected by web/app.innovate.lab server block."
fi

# 8.4 Key Config / Site Files
if [[ -f /etc/nginx/nginx.conf ]]; then
    check_pass "Main Nginx config exists (/etc/nginx/nginx.conf)."
else
    check_fail "Missing /etc/nginx/nginx.conf."
fi

if [[ -f /etc/nginx/sites-available/web.innovate.lab ]]; then
    check_pass "Site config exists (/etc/nginx/sites-available/web.innovate.lab)."
else
    check_fail "Missing /etc/nginx/sites-available/web.innovate.lab."
fi

if [[ -f /etc/nginx/sites-available/app.innovate.lab ]]; then
    check_pass "Site config exists (/etc/nginx/sites-available/app.innovate.lab)."
else
    check_fail "Missing /etc/nginx/sites-available/app.innovate.lab."
fi

if [[ -L /etc/nginx/sites-enabled/web.innovate.lab || -f /etc/nginx/sites-enabled/web.innovate.lab ]]; then
    check_pass "web.innovate.lab is enabled in sites-enabled."
else
    check_warn "web.innovate.lab is not enabled in /etc/nginx/sites-enabled."
fi

if [[ -L /etc/nginx/sites-enabled/app.innovate.lab || -f /etc/nginx/sites-enabled/app.innovate.lab ]]; then
    check_pass "app.innovate.lab is enabled in sites-enabled."
else
    check_warn "app.innovate.lab is not enabled in /etc/nginx/sites-enabled."
fi

# 8.5 Web content roots
if [[ -d /var/www/web.innovate.lab/html ]]; then
    check_pass "Web root exists (/var/www/web.innovate.lab/html)."
else
    check_fail "Web root missing (/var/www/web.innovate.lab/html)."
fi

if [[ -f /var/www/web.innovate.lab/html/indexwillmcneaw0421151.html ]]; then
    check_pass "Expected web index file exists (indexwillmcneaw0421151.html)."
else
    check_warn "Expected web index file not found." "Expected /var/www/web.innovate.lab/html/indexwillmcneaw0421151.html"
fi

if [[ -d /home/mcnea/app.innovate.lab/html ]]; then
    check_pass "App root exists (/home/mcnea/app.innovate.lab/html)."
else
    check_warn "App root missing (/home/mcnea/app.innovate.lab/html)."
fi

# 8.6 Local HTTP response check (non-fatal)
if command -v curl >/dev/null 2>&1; then
    HTTP_CODE="$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 http://127.0.0.1/ 2>/dev/null || true)"
    if [[ "${HTTP_CODE}" =~ ^(200|301|302|304)$ ]]; then
        check_pass "Local HTTP probe on 127.0.0.1 returned ${HTTP_CODE}."
    else
        check_warn "Local HTTP probe on 127.0.0.1 returned '${HTTP_CODE:-no response}'." "Service may be up but vhost/index may differ."
    fi
fi

# ------------------------------------------------------------------------------
# SECTION 9: STORAGE, SAMBA & SSSD/LDAP AUDIT
# ------------------------------------------------------------------------------
log_section "Section 9: Storage (LVM/FSTAB), Samba & SSSD/LDAP Validation"

# 9.1 LVM presence
if command -v vgs >/dev/null 2>&1 && vgs --noheadings -o vg_name 2>/dev/null | grep -qw "vg_storage"; then
    check_pass "LVM volume group 'vg_storage' exists."
else
    check_fail "LVM volume group 'vg_storage' not found." "$(vgs --noheadings -o vg_name 2>/dev/null | tr -s ' ' || echo 'vgs unavailable')"
fi

if command -v lvs >/dev/null 2>&1; then
    LVS_OUT="$(lvs --noheadings -o lv_name vg_storage 2>/dev/null | tr -s ' ' || true)"
    if echo "${LVS_OUT}" | grep -qw "lv_public" && echo "${LVS_OUT}" | grep -qw "lv_engineering"; then
        check_pass "LVM logical volumes 'lv_public' and 'lv_engineering' exist."
    else
        check_fail "Expected LVM logical volumes missing in vg_storage." "${LVS_OUT:-none}"
    fi
else
    check_warn "'lvs' command not found; cannot verify logical volumes."
fi

# 9.2 fstab / mountpoints
if [[ -f /etc/fstab ]] && grep -q "/srv/storage/public" /etc/fstab && grep -q "/srv/storage/engineering" /etc/fstab; then
    check_pass "/etc/fstab contains storage mount entries for public and engineering."
else
    check_fail "/etc/fstab missing expected storage mount entries."
fi

for MP in /srv/storage/public /srv/storage/engineering; do
    if [[ -d "${MP}" ]]; then
        check_pass "Mountpoint exists: ${MP}"
    else
        check_fail "Mountpoint missing: ${MP}"
    fi
    if findmnt -rn "${MP}" >/dev/null 2>&1; then
        check_pass "Filesystem is mounted: ${MP} ($(findmnt -rn -o SOURCE "${MP}" 2>/dev/null))"
    else
        check_fail "Filesystem is NOT mounted: ${MP}"
    fi
done

# 9.3 Samba service/config
if systemctl is-active --quiet smbd; then
    check_pass "Samba service ('smbd') is ACTIVE."
else
    check_fail "Samba service ('smbd') is NOT active!" "$(systemctl status smbd --no-pager -l 2>&1 | tail -n 5)"
fi

if command -v testparm >/dev/null 2>&1; then
    if testparm -s /etc/samba/smb.conf >/dev/null 2>&1; then
        check_pass "Samba configuration syntax is valid (testparm)."
    else
        check_fail "Samba configuration test failed (testparm)!" "$(testparm -s /etc/samba/smb.conf 2>&1 | tail -n 10)"
    fi
else
    check_warn "'testparm' not found; cannot validate smb.conf syntax."
fi

if [[ -f /etc/samba/smb.conf ]]; then
    if grep -q "^\[Public\]" /etc/samba/smb.conf && grep -q "^\[Engineering\]" /etc/samba/smb.conf; then
        check_pass "smb.conf defines [Public] and [Engineering] shares."
    else
        check_fail "smb.conf missing expected [Public]/[Engineering] share definitions."
    fi
    if grep -q "path = /srv/storage/public" /etc/samba/smb.conf && grep -q "path = /srv/storage/engineering" /etc/samba/smb.conf; then
        check_pass "smb.conf share paths point to /srv/storage/public and /srv/storage/engineering."
    else
        check_warn "smb.conf share paths do not match expected storage paths."
    fi
else
    check_fail "Missing /etc/samba/smb.conf."
fi

# 9.4 SSSD / LDAP integration
if systemctl is-active --quiet sssd; then
    check_pass "SSSD service ('sssd') is ACTIVE."
else
    check_fail "SSSD service ('sssd') is NOT active!" "$(systemctl status sssd --no-pager -l 2>&1 | tail -n 5)"
fi

if [[ -f /etc/sssd/sssd.conf ]]; then
    check_pass "SSSD config exists (/etc/sssd/sssd.conf)."
    SSSD_MODE="$(stat -c '%a' /etc/sssd/sssd.conf 2>/dev/null || echo '')"
    if [[ "${SSSD_MODE}" == "600" ]]; then
        check_pass "SSSD config permissions are restrictive (600)."
    else
        check_warn "SSSD config permissions are '${SSSD_MODE}', expected 600."
    fi
    if grep -q "domains = innovate.lab" /etc/sssd/sssd.conf && grep -q "ldap_uri = ldap://10.20.1.153:389" /etc/sssd/sssd.conf; then
        check_pass "SSSD config contains expected domain and LDAP URI."
    else
        check_warn "SSSD config does not fully match expected domain/LDAP URI." "Check domains/ldap_uri in /etc/sssd/sssd.conf"
    fi
else
    check_fail "Missing /etc/sssd/sssd.conf."
fi

if command -v getent >/dev/null 2>&1; then
    if getent passwd alice >/dev/null 2>&1; then
        check_pass "LDAP/SSSD lookup succeeded for user 'alice' (getent passwd alice)."
    else
        check_warn "getent passwd alice returned no result." "LDAP server may be unreachable or user may not exist."
    fi
fi

# ------------------------------------------------------------------------------
# SECTION 10: OBSERVABILITY (RSYSLOG & SNMP) AUDIT
# ------------------------------------------------------------------------------
log_section "Section 10: Observability (Rsyslog & SNMP) Validation"

# 10.1 rsyslog
if systemctl is-active --quiet rsyslog; then
    check_pass "Rsyslog service ('rsyslog') is ACTIVE."
else
    check_fail "Rsyslog service ('rsyslog') is NOT active!" "$(systemctl status rsyslog --no-pager -l 2>&1 | tail -n 5)"
fi

if [[ -f /etc/rsyslog.conf ]]; then
    check_pass "rsyslog config exists (/etc/rsyslog.conf)."
    if grep -q 'module(load="imudp")' /etc/rsyslog.conf && grep -q 'module(load="imtcp")' /etc/rsyslog.conf; then
        check_pass "rsyslog is configured to load UDP and TCP reception modules."
    else
        check_fail "rsyslog missing imudp/imtcp module configuration."
    fi
    if grep -q 'port="514"' /etc/rsyslog.conf; then
        check_pass "rsyslog is configured for port 514."
    else
        check_fail "rsyslog port 514 configuration not found."
    fi
else
    check_fail "Missing /etc/rsyslog.conf."
fi

if ss -ulpn | grep -qE ":514\s"; then
    check_pass "rsyslog is listening on UDP port 514."
else
    check_warn "rsyslog not listening on UDP port 514."
fi

if ss -tlpn | grep -qE ":514\s"; then
    check_pass "rsyslog is listening on TCP port 514."
else
    check_warn "rsyslog not listening on TCP port 514."
fi

# 10.2 SNMP
if systemctl is-active --quiet snmpd; then
    check_pass "SNMP service ('snmpd') is ACTIVE."
else
    check_fail "SNMP service ('snmpd') is NOT active!" "$(systemctl status snmpd --no-pager -l 2>&1 | tail -n 5)"
fi

if ss -ulpn | grep -qE ":161\s"; then
    check_pass "snmpd is listening on UDP port 161."
else
    check_fail "snmpd is NOT listening on UDP port 161."
fi

SNMP_CONF=""
if [[ -f /etc/snmp/snmpd.conf ]]; then
    SNMP_CONF="/etc/snmp/snmpd.conf"
elif [[ -f /etc/snmp/snmp.conf ]]; then
    SNMP_CONF="/etc/snmp/snmp.conf"
fi

if [[ -n "${SNMP_CONF}" ]]; then
    check_pass "SNMP config file found (${SNMP_CONF})."
    if grep -q "agentAddress" "${SNMP_CONF}" && grep -q "127.0.0.1:161" "${SNMP_CONF}" && grep -q "172.168.0.250:161" "${SNMP_CONF}"; then
        check_pass "SNMP agentAddress includes localhost and LAN address (172.168.0.250:161)."
    else
        check_warn "SNMP agentAddress does not fully match expected values." "$(grep -E '^agentAddress' "${SNMP_CONF}" 2>/dev/null || echo 'agentAddress not found')"
    fi
else
    check_fail "No SNMP config found at /etc/snmp/snmpd.conf or /etc/snmp/snmp.conf."
fi

# ------------------------------------------------------------------------------
# SECTION 11: WIREGUARD VPN AUDIT
# ------------------------------------------------------------------------------
log_section "Section 11: WireGuard VPN Validation"

# 11.1 Service / interface
if systemctl is-active --quiet wg-quick@wg0; then
    check_pass "WireGuard service ('wg-quick@wg0') is ACTIVE."
else
    check_fail "WireGuard service ('wg-quick@wg0') is NOT active!" "$(systemctl status wg-quick@wg0 --no-pager -l 2>&1 | tail -n 5)"
fi

if ip link show wg0 >/dev/null 2>&1; then
    WG_STATE="$(ip -br link show wg0 2>/dev/null | awk '{print $2}')"
    WG_ADDR="$(ip -br addr show wg0 2>/dev/null | awk '{print $3}')"
    check_pass "WireGuard interface 'wg0' exists (State: ${WG_STATE}, Addr: ${WG_ADDR:-None})."
else
    check_fail "WireGuard interface 'wg0' does not exist."
fi

# 11.2 Config file
if [[ -f /etc/wireguard/wg0.conf ]]; then
    check_pass "WireGuard config exists (/etc/wireguard/wg0.conf)."
    WG_MODE="$(stat -c '%a' /etc/wireguard/wg0.conf 2>/dev/null || echo '')"
    if [[ "${WG_MODE}" == "600" || "${WG_MODE}" == "640" ]]; then
        check_pass "WireGuard config permissions are restrictive (${WG_MODE})."
    else
        check_warn "WireGuard config permissions are '${WG_MODE}', expected 600/640."
    fi
    if grep -q "^Address = 10.100.0.1/24" /etc/wireguard/wg0.conf; then
        check_pass "WireGuard config sets Address 10.100.0.1/24."
    else
        check_warn "WireGuard Address does not match expected 10.100.0.1/24."
    fi
    if grep -q "^ListenPort = 51820" /etc/wireguard/wg0.conf; then
        check_pass "WireGuard config sets ListenPort 51820."
    else
        check_fail "WireGuard ListenPort 51820 not found in wg0.conf."
    fi
    if grep -q "^\\[Peer\\]" /etc/wireguard/wg0.conf; then
        check_pass "WireGuard config contains at least one [Peer] block."
    else
        check_warn "WireGuard config has no [Peer] block."
    fi
else
    check_fail "Missing /etc/wireguard/wg0.conf."
fi

# 11.3 Listening port / runtime
if ss -ulpn | grep -qE ":51820\s"; then
    check_pass "WireGuard is listening on UDP port 51820."
else
    check_warn "UDP port 51820 not observed in ss output." "wg-quick may still be active; confirm with 'sudo wg show'."
fi

if command -v wg >/dev/null 2>&1; then
    if wg show wg0 >/dev/null 2>&1; then
        check_pass "'wg show wg0' reports tunnel status."
    else
        check_warn "'wg show wg0' did not return tunnel details."
    fi
fi

# ------------------------------------------------------------------------------
# 12. FINAL SCORECARD & AUDIT SUMMARY
# ------------------------------------------------------------------------------
echo ""
echo -e "${COLOR_TITLE}======================================================================${COLOR_RESET}"
echo -e "${COLOR_TITLE}                     APPLIANCE AUDIT SCORECARD                        ${COLOR_RESET}"
echo -e "${COLOR_TITLE}======================================================================${COLOR_RESET}"
echo -e " Total Checks Conducted : ${COLOR_BOLD}${TOTAL_TESTS}${COLOR_RESET}"
echo -e " Passed Checks          : ${COLOR_PASS}${PASSED_TESTS}${COLOR_RESET}"
echo -e " Failed Checks          : ${COLOR_FAIL}${FAILED_TESTS}${COLOR_RESET}"
echo -e " Warnings               : ${COLOR_WARN}${WARNING_TESTS}${COLOR_RESET}"
echo -e "${COLOR_TITLE}----------------------------------------------------------------------${COLOR_RESET}"

if [[ "${FAILED_TESTS}" -eq 0 ]]; then
    echo -e "${COLOR_PASS}${COLOR_BOLD}OVERALL VERIFICATION STATUS: PASSED${COLOR_RESET}"
    echo -e "${COLOR_PASS}All appliance services, hardening policies, and routing rules are compliant.${COLOR_RESET}"
    exit 0
else
    echo -e "${COLOR_FAIL}${COLOR_BOLD}OVERALL VERIFICATION STATUS: FAILED (${FAILED_TESTS} failures)${COLOR_RESET}"
    echo -e "${COLOR_FAIL}Appliance configuration drift or service degradation detected. Review failures above.${COLOR_RESET}"
    exit 1
fi
