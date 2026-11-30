#!/bin/bash
# MD05 SS10 Bai 04 - Docker-aware firewall enforcement.
# Idempotent: safe to run on boot, UFW reload, and Docker restart.
set -e

CHAIN="SS10_UFW_DOCKER"
EXT_IF="enp1s0"

# Wait for Docker to create DOCKER-USER (ExecStartPost may race with chain creation).
for i in $(seq 1 20); do
  iptables -n -L DOCKER-USER >/dev/null 2>&1 && break
  sleep 1
done
iptables -n -L DOCKER-USER >/dev/null 2>&1 || exit 0

# Remove only rules introduced by this assignment.
iptables -D DOCKER-USER -j "$CHAIN" 2>/dev/null || true
iptables -F "$CHAIN" 2>/dev/null || true
iptables -X "$CHAIN" 2>/dev/null || true

iptables -N "$CHAIN"

# Responses and already-accepted flows must keep working (outbound DNS, pulls, container traffic).
iptables -A "$CHAIN" -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

# Published host port is DNATed before DOCKER-USER; match the ORIGINAL destination port.
iptables -A "$CHAIN" -i "$EXT_IF" -p tcp -m conntrack --ctorigdstport 8080 -j ACCEPT
iptables -A "$CHAIN" -i "$EXT_IF" -p tcp -m conntrack --ctorigdstport 8081 -j DROP

# Default-deny for all other externally initiated Docker-forwarded traffic.
iptables -A "$CHAIN" -i "$EXT_IF" -j DROP

# Everything else (docker0 internal traffic, host-originated traffic) is unaffected.
iptables -A "$CHAIN" -j RETURN

# Evaluate our chain before Docker's own forwarding rules.
iptables -I DOCKER-USER 1 -j "$CHAIN"
