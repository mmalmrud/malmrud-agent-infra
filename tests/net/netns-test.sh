#!/usr/bin/env bash
# Rootless routed test of the PIWEB-FLEET ruleset (userns + netns; no docker, no root).
# Topology: agent -- router(FORWARD->DOCKER-USER->PIWEB-FLEET) -- gateway(.2) / world(LAN+internet addrs)
# NOT covered: the L2 same-bridge path (needs br_netfilter, i.e. real root + docker).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ ${INNER:-} != 1 ]]; then exec env INNER=1 unshare -Urnm bash "$0"; fi
fw="$here/../../scripts/firewall-apply"
# always use the test fixture, never the repo-root agents.yaml
export AGENTS_YAML="$here/agents.yaml" PIWEB_DNS="${PIWEB_DNS:-192.168.1.1}"
mkdir -p /tmp/piweb-nstest; export XDG_RUNTIME_DIR=/tmp/piweb-nstest
mkns() { unshare -n sleep 600 >/dev/null 2>&1 & echo $!; }
A=$(mkns); G=$(mkns); W=$(mkns); sleep 0.3
# kill the netns holders AND every background listener (they would otherwise outlive the test)
trap 'kill "$A" "$G" "$W" $(jobs -p) 2>/dev/null || true' EXIT
ip link add va type veth peer name ra; ip link set va netns "$A"
ip link add vg type veth peer name rg; ip link set vg netns "$G"
ip link add vw type veth peer name rw; ip link set vw netns "$W"
nsx() { nsenter -t "$1" -n "${@:2}"; }
# router
ip addr add 172.30.1.1/24 dev ra; ip addr add 10.99.0.1/24 dev rg; ip addr add 10.98.0.1/24 dev rw
for d in ra rg rw lo; do ip link set $d up; done
ip route add 172.30.1.2/32 dev rg; ip addr add 172.30.1.1/32 dev rg 2>/dev/null || true
ip route add 172.30.1.3/32 dev rg   # llm-proxy (shares the gateway namespace here)
echo 1 > /proc/sys/net/ipv4/ip_forward
# agent
nsx "$A" ip addr add 172.30.1.10/24 dev va; nsx "$A" ip link set va up; nsx "$A" ip link set lo up
nsx "$A" ip route add default via 172.30.1.1; nsx "$A" ip route add 172.30.1.2/32 via 172.30.1.1 dev va
nsx "$A" ip route add 172.30.1.3/32 via 172.30.1.1 dev va
# gateway at .2
nsx "$G" ip addr add 172.30.1.2/32 dev vg; nsx "$G" ip link set vg up; nsx "$G" ip link set lo up
nsx "$G" ip addr add 172.30.1.3/32 dev vg
nsx "$G" ip route add 172.30.1.1/32 dev vg; nsx "$G" ip route add 172.30.1.0/24 via 172.30.1.1
# world: LAN host, tailscale host, internet host
nsx "$W" ip link set vw up; nsx "$W" ip link set lo up
nsx "$W" ip addr add 10.98.0.2/24 dev vw
for a in 192.168.1.50 192.168.1.60 100.100.1.1 8.8.8.8; do nsx "$W" ip addr add "$a"/32 dev vw; done
nsx "$W" ip route add default via 10.98.0.1
nsx "$G" ip route add default via 10.99.0.1 2>/dev/null || true
nsx "$G" ip addr add 10.99.0.2/24 dev vg; nsx "$G" ip route add default via 10.99.0.1 || true
ip route add 192.168.1.50/32 via 10.98.0.2; ip route add 192.168.1.60/32 via 10.98.0.2
ip route add 100.100.1.1/32 via 10.98.0.2; ip route add 8.8.8.8/32 via 10.98.0.2
# DOCKER-USER stand-in (iptables shim: nothing to swap, create chain + FORWARD jump like docker)
iptables -N DOCKER-USER; iptables -I FORWARD -j DOCKER-USER; iptables -A DOCKER-USER -j RETURN
# apply (bypass root/sysctl/br_netfilter: --dry-run doc fed to restore, then jump)
"$fw" --dry-run | grep -v '^# would' | iptables-restore --noflush
n1=$(iptables -S PIWEB-FLEET | grep -c -- '-A')
iptables -I DOCKER-USER 1 -j PIWEB-FLEET
iptables -I INPUT 1 -j PIWEB-FLEET-INPUT
# second apply must be idempotent
"$fw" --dry-run | grep -v '^# would' | iptables-restore --noflush
n2=$(iptables -S PIWEB-FLEET | grep -c -- '-A')
[[ $n1 -eq $n2 && $n1 -gt 0 ]] || { echo "FAIL idempotency: $n1 vs $n2"; exit 1; }
echo "rules in chain: $(iptables -S PIWEB-FLEET | grep -c -- '-A')"

pass=0; fail=0
tcp() { nsx "$1" timeout 3 bash -c "echo hi >/dev/tcp/$2/$3" 2>/dev/null; }
listen() { # ns ip port : accept-loop TCP listener (python; no nc needed)
  nsenter -t "$1" -n python3 -c "
import socket,sys
s=socket.socket(); s.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1); s.bind((sys.argv[1],int(sys.argv[2]))); s.listen(5)
while True:
    c,_=s.accept(); c.close()" "$2" "$3" & }
listen "$W" 192.168.1.50 22; listen "$W" 192.168.1.60 22; listen "$W" 100.100.1.1 22; listen "$W" 8.8.8.8 443
listen "$G" 172.30.1.3 8080; listen "$G" 172.30.1.3 8504; listen "$G" 172.30.1.2 8504; listen "$A" 172.30.1.10 8504
sleep 1
expect() { # desc want(0/1) cmd...
  local d=$1 want=$2; shift 2
  if "$@"; then got=0; else got=1; fi
  if [[ $got -eq $want ]]; then echo "PASS $d"; pass=$((pass+1)); else echo "FAIL $d"; fail=$((fail+1)); fi
}
# control: with the jump removed, agent -> gateway must work (proves the block is the firewall)
iptables -D DOCKER-USER -j PIWEB-FLEET
expect "control: agent -> gateway works without firewall" 0 tcp "$A" 172.30.1.2 8504
iptables -I DOCKER-USER 1 -j PIWEB-FLEET
listen_host() { python3 -c "
import socket,sys
s=socket.socket(); s.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1); s.bind(('172.30.1.1',2222)); s.listen(5)
while True:
    c,_=s.accept(); c.close()" & }
listen_host; sleep 0.5
iptables -D INPUT -j PIWEB-FLEET-INPUT
expect "control: agent -> router/host 172.30.1.1:2222 works without INPUT chain" 0 tcp "$A" 172.30.1.1 2222
iptables -I INPUT 1 -j PIWEB-FLEET-INPUT
expect "agent -> router/host 172.30.1.1:2222 blocked" 1 tcp "$A" 172.30.1.1 2222
expect "agent -> router/host 10.98.0.1:2222 (other iface) blocked" 1 tcp "$A" 10.98.0.1 2222
expect "agent -> gateway :8504 NEW blocked"      1 tcp "$A" 172.30.1.2 8504
expect "gateway -> agent :8504 allowed (+reply)" 0 tcp "$G" 172.30.1.10 8504
expect "agent -> granted LAN 192.168.1.50:22"    0 tcp "$A" 192.168.1.50 22
expect "agent -> ungranted LAN 192.168.1.60:22"  1 tcp "$A" 192.168.1.60 22
expect "agent -> tailscale 100.100.1.1"          1 tcp "$A" 100.100.1.1 22
expect "agent -> internet 8.8.8.8:443"           0 tcp "$A" 8.8.8.8 443
expect "agent -> llm-proxy .3:8080 allowed"      0 tcp "$A" 172.30.1.3 8080
expect "agent -> llm-proxy .3 other port blocked" 1 tcp "$A" 172.30.1.3 8504
echo "pass=$pass fail=$fail"; [[ $fail -eq 0 ]]
