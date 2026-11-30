#!/bin/sh

set -eu

REPO_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
IPV6_TEST_ROOT=$(mktemp -d /tmp/sb-forward-ipv6-test.XXXXXX)
trap 'rm -rf "$IPV6_TEST_ROOT"' EXIT HUP INT TERM
mkdir -p "$IPV6_TEST_ROOT/bin"

cat >"$IPV6_TEST_ROOT/bin/ip" <<'EOF'
#!/bin/sh
printf '2: eth0    inet6 2001:db8::55/64 scope global\n'
EOF
cat >"$IPV6_TEST_ROOT/bin/getent" <<'EOF'
#!/bin/sh
[ "${FW_DNS_FAIL:-0}" != 1 ] || exit 2
[ "$2" != unavailable.example ] || exit 2
if [ "${FW_DNS_AAAA_ONLY:-0}" = 1 ]; then printf '2001:db8::9 target.example\n'; exit 0; fi
[ "${FW_BUSYBOX_DNS:-0}" != 1 ] || [ "$1" = hosts ] || exit 2
printf '%s STREAM target.example\n' "${FW_DNS_IP:-198.51.100.42}"
EOF
cat >"$IPV6_TEST_ROOT/bin/iptables" <<'EOF'
#!/bin/sh
printf 'iptables %s\n' "$*" >>"$FW_LOG"
if [ -n "${FW_FAIL_KERNEL_PORT:-}" ]; then
  case "$*" in *"--dport $FW_FAIL_KERNEL_PORT"*) exit 1 ;; esac
fi
EOF
cat >"$IPV6_TEST_ROOT/bin/iptables-save" <<'EOF'
#!/bin/sh
[ "${FW_NO_IPTABLES:-0}" != 1 ] || exit 127
printf '*filter\nCOMMIT\n'
EOF
cat >"$IPV6_TEST_ROOT/bin/iptables-restore" <<'EOF'
#!/bin/sh
cat >/dev/null
printf 'iptables-restore\n' >>"$FW_LOG"
EOF
cat >"$IPV6_TEST_ROOT/bin/sysctl" <<'EOF'
#!/bin/sh
printf 'sysctl %s\n' "$*" >>"$FW_LOG"
EOF
cat >"$IPV6_TEST_ROOT/bin/socat" <<'EOF'
#!/bin/sh
exit 0
EOF
cat >"$IPV6_TEST_ROOT/bin/sing-box" <<'EOF'
#!/bin/sh
[ "$1" = check ]
EOF
cat >"$IPV6_TEST_ROOT/bin/systemctl" <<'EOF'
#!/bin/sh
[ "$SB_PLATFORM" != alpine ] || exit 99
printf 'systemctl %s\n' "$*" >>"$FW_LOG"
action=$1; shift
[ "${1:-}" != --quiet ] || shift
unit=${1:-}
case "$action" in
  is-active) [ -f "$FW_STATE/active/$unit" ] ;;
  is-enabled) [ -f "$FW_STATE/enabled/$unit" ] ;;
  enable) touch "$FW_STATE/enabled/$unit" ;;
  disable) rm -f "$FW_STATE/enabled/$unit" ;;
  start|restart)
    if [ -f "$FW_STATE/fail-start" ]; then rm "$FW_STATE/fail-start"; exit 1; fi
    touch "$FW_STATE/active/$unit" ;;
  stop)
    if [ -f "$FW_STATE/fail-stop" ]; then rm "$FW_STATE/fail-stop"; exit 1; fi
    rm -f "$FW_STATE/active/$unit" ;;
  daemon-reload|show-environment) : ;;
  *) exit 1 ;;
esac
EOF
cat >"$IPV6_TEST_ROOT/bin/rc-service" <<'EOF'
#!/bin/sh
[ ! -e /proc/$$/fd/8 ] && [ ! -e /proc/$$/fd/9 ] || exit 98
printf 'rc-service %s\n' "$*" >>"$FW_LOG"
unit=$1; action=$2
case "$action" in
  status) [ -f "$FW_STATE/active/$unit" ] ;;
  start|restart)
    if [ -f "$FW_STATE/fail-start" ]; then rm "$FW_STATE/fail-start"; exit 1; fi
    touch "$FW_STATE/active/$unit" ;;
  stop)
    if [ -f "$FW_STATE/fail-stop" ]; then rm "$FW_STATE/fail-stop"; exit 1; fi
    rm -f "$FW_STATE/active/$unit" ;;
  *) exit 1 ;;
esac
EOF
cat >"$IPV6_TEST_ROOT/bin/rc-update" <<'EOF'
#!/bin/sh
printf 'rc-update %s\n' "$*" >>"$FW_LOG"
case "$1" in
  add) touch "$FW_STATE/enabled/$2" ;;
  del) rm -f "$FW_STATE/enabled/$2" ;;
  show) for file in "$FW_STATE/enabled"/*; do [ -f "$file" ] || continue; printf '%s | default\n' "${file##*/}"; done ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$IPV6_TEST_ROOT/bin"/*

run_platform() (
  export SB_PLATFORM=$1
  export FW_STATE=$IPV6_TEST_ROOT/$1
  mkdir -p "$FW_STATE/active" "$FW_STATE/enabled" "$FW_STATE/services" "$FW_STATE/home/forwards" "$FW_STATE/home/nodes"
  export PATH="$IPV6_TEST_ROOT/bin:$PATH"
  export FW_LOG=$FW_STATE/log
  export SB_HOME=$FW_STATE/home
  export SB_FORWARD_DIR=$SB_HOME/forwards
  export SB_FORWARD_SYSTEMD_DIR=$FW_STATE/services
  export SB_FORWARD_OPENRC_DIR=$FW_STATE/services
  export SB_FORWARD_SYSCTL_FILE=$FW_STATE/sysctl.conf
  export SB_FORWARD_SYNC_LOCK=$FW_STATE/sync.lock
  export SB_FORWARD_SKIP_SCHEDULER=1
  export SB_FORWARD_BACKEND=auto
  . "$REPO_DIR/lib/common.sh"
  . "$REPO_DIR/lib/forward.sh"

  for invalid in ':::' '2001::db8::1' ':1:2:3:4:5:6:7:8' '1:2:3:4:5:6:7:8:' '10.0.0.1'; do
    if forward_validate_listen "$invalid"; then printf 'accepted invalid listener: %s\n' "$invalid" >&2; exit 1; fi
  done
  if (command_forward_add --listen-address :: --listen-port 30100 --target-host 2001:db8::1) >/dev/null 2>&1; then exit 1; fi
  if (command_forward_add --listen-address :: --listen-port 30100 --target-host unavailable.example) >/dev/null 2>&1; then exit 1; fi
  [ ! -f "$SB_FORWARD_DIR/forward-30100.json" ]

  command_forward_add --name wildcard --listen-address :: --listen-port 30105 --target-host 198.51.100.42 --protocol both --public-address 2400:abcd::11 >/dev/null
  jq -e '.public == {address:"2400:abcd::11",port:30105}' "$SB_FORWARD_DIR/wildcard.json" >/dev/null
  [ "$(jq -r '.listen_address' "$SB_FORWARD_DIR/wildcard.json")" = 2001:db8::55 ]
  command_forward_change wildcard --listen-address fd00::5 --public-address 2400:abcd::10 --public-port 30110 >/dev/null
  jq -e '.public == {address:"2400:abcd::10",port:30110} and .listen_address=="fd00::5" and .listen_port==30105' "$SB_FORWARD_DIR/wildcard.json" >/dev/null
  command_forward_list | grep -Fq '[2400:abcd::10]:30110'
  command_forward_change wildcard --target-port 32005 >/dev/null
  jq -e '.public.port == 30110 and .target.port == 32005' "$SB_FORWARD_DIR/wildcard.json" >/dev/null
  if (command_forward_change wildcard --public-address fd00::6) >/dev/null 2>&1; then exit 1; fi
  command_forward_change wildcard --clear-public >/dev/null
  jq -e 'has("public") | not' "$SB_FORWARD_DIR/wildcard.json" >/dev/null
  command_forward_delete wildcard >/dev/null

  FW_BUSYBOX_DNS=1 command_forward_add --name ipv6-ddns --listen-address '[::1]' --listen-port 30101 --target-host target.example --target-port 30201 --protocol both >/dev/null
  config=$SB_FORWARD_DIR/ipv6-ddns.json
  [ "$(jq -r '.listen_address' "$config")" = ::1 ]
  [ "$(jq -r '.resolved_ip' "$config")" = 198.51.100.42 ]
  tcp_unit=$(forward_socat_service_file "$(forward_socat_unit_name ipv6-ddns tcp)")
  udp_unit=$(forward_socat_service_file "$(forward_socat_unit_name ipv6-ddns udp)")
  grep -Fq 'TCP6-LISTEN:30101,reuseaddr,fork,bind=[::1],ipv6only=1 TCP4:198.51.100.42:30201' "$FW_STATE/services/$tcp_unit"
  udp_config=$SB_FORWARD_RUNTIME_DIR/"$(forward_socat_unit_name ipv6-ddns udp)".json
  jq -e '.inbounds[0] | .listen == "::1" and .network == "udp" and .override_address == "198.51.100.42" and .override_port == 30201' "$udp_config" >/dev/null
  grep -Fq "run -c $udp_config" "$FW_STATE/services/$udp_unit"
  [ -f "$FW_STATE/active/$tcp_unit" ]; [ -f "$FW_STATE/active/$udp_unit" ]
  if [ "$SB_PLATFORM" = alpine ]; then
    test -x "$FW_STATE/services/$tcp_unit"
    grep -Fq 'supervisor="supervise-daemon"' "$FW_STATE/services/$tcp_unit"
    sh -n "$FW_STATE/services/$tcp_unit"
  fi

  : >"$FW_LOG"
  command_forward_sync --quiet
  if grep -Eq '(restart| start )' "$FW_LOG"; then printf 'unchanged relay restarted\n' >&2; exit 1; fi
  FW_DNS_IP=203.0.113.88 command_forward_sync --quiet
  [ "$(jq -r '.resolved_ip' "$config")" = 203.0.113.88 ]
  grep -Fq 'TCP4:203.0.113.88:30201' "$FW_STATE/services/$tcp_unit"
  FW_DNS_FAIL=1 command_forward_sync --quiet
  FW_DNS_AAAA_ONLY=1 command_forward_sync --quiet
  FW_DNS_IP=999.1.1.1 command_forward_sync --quiet
  [ "$(jq -r '.resolved_ip' "$config")" = 203.0.113.88 ]

  cp "$config" "$FW_STATE/before.json"
  cp "$FW_STATE/services/$tcp_unit" "$FW_STATE/before-service"
  touch "$FW_STATE/fail-start"
  if FW_DNS_IP=203.0.113.99 command_forward_sync --quiet; then printf 'startup failure ignored\n' >&2; exit 1; fi
  cmp "$config" "$FW_STATE/before.json"
  cmp "$FW_STATE/services/$tcp_unit" "$FW_STATE/before-service"
  [ -f "$FW_STATE/active/$tcp_unit" ]; [ -f "$FW_STATE/enabled/$tcp_unit" ]

  touch "$FW_STATE/fail-stop"
  if command_forward_set_enabled false ipv6-ddns >/dev/null 2>&1; then exit 1; fi
  cmp "$config" "$FW_STATE/before.json"
  [ -f "$FW_STATE/active/$tcp_unit" ]
  if (command_forward_change ipv6-ddns --target-host unavailable.example) >/dev/null 2>&1; then exit 1; fi
  [ "$(jq -r '.target.host' "$config")" = target.example ]

  # A stopped/unregistered service snapshot must be recoverable too.
  cp "$FW_STATE/services/$tcp_unit" "$FW_STATE/before-service"
  forward_socat_service_action stop "$tcp_unit"
  forward_socat_service_disable "$tcp_unit"
  touch "$FW_STATE/fail-start"
  if FW_DNS_IP=203.0.113.99 command_forward_sync --quiet; then exit 1; fi
  [ ! -e "$FW_STATE/active/$tcp_unit" ]; [ ! -e "$FW_STATE/enabled/$tcp_unit" ]
  cmp "$FW_STATE/services/$tcp_unit" "$FW_STATE/before-service"
  command_forward_sync --quiet

  # Keep legacy IPv4 on the kernel backend beside the IPv6 relays.
  command_forward_add --name legacy --listen-port 30102 --target-host 198.51.100.12 --target-port 30202 >/dev/null
  jq 'del(.listen_address)' "$SB_FORWARD_DIR/legacy.json" >"$FW_STATE/legacy-old.json"
  mv "$FW_STATE/legacy-old.json" "$SB_FORWARD_DIR/legacy.json"
  : >"$FW_LOG"
  command_forward_sync --quiet
  grep -Fq -- '--dport 30102 -j DNAT --to-destination 198.51.100.12:30202' "$FW_LOG"
  if grep -Fq -- '--dport 30101 -j DNAT' "$FW_LOG"; then printf 'IPv6 entered IPv4 DNAT plan\n' >&2; exit 1; fi
  [ -f "$FW_STATE/services/$tcp_unit" ]
  : >"$FW_LOG"
  if FW_FAIL_KERNEL_PORT=30202 command_forward_sync --quiet; then exit 1; fi
  grep -Fq iptables-restore "$FW_LOG"
  [ -f "$FW_STATE/active/$tcp_unit" ]

  command_forward_delete legacy >/dev/null
  [ -f "$FW_STATE/services/$tcp_unit" ]
  command_forward_change ipv6-ddns --target-host 198.51.100.50 --target-port 30203 --protocol udp >/dev/null
  [ ! -e "$FW_STATE/services/$tcp_unit" ]
  jq -e '.inbounds[0] | .override_address == "198.51.100.50" and .override_port == 30203' "$udp_config" >/dev/null
  FW_NO_IPTABLES=1 command_forward_set_enabled false ipv6-ddns >/dev/null
  [ ! -e "$FW_STATE/services/$udp_unit" ]
  command_forward_set_enabled true ipv6-ddns >/dev/null
  [ -f "$FW_STATE/services/$udp_unit" ]
  command_forward_list | grep -Fq '[::1]:30101'
  command_forward_status | grep -Fq 'ipv6-ddns [udp]: 运行中'
  FW_NO_IPTABLES=1 command_forward_delete ipv6-ddns >/dev/null
  [ ! -e "$FW_STATE/services/$udp_unit" ]
  [ ! -e "$config" ]
  [ ! -e "$udp_config" ]
  printf 'IPv6 -> IPv4/DDNS forwarding lifecycle passed (%s).\n' "$SB_PLATFORM"
)

run_platform systemd
run_platform alpine
