#!/bin/sh

set -eu

REPO_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TEST_ROOT=$(mktemp -d /tmp/sb-menu-layout-test.XXXXXX)
trap 'rm -rf "$TEST_ROOT"' EXIT HUP INT TERM
TEST_HOME=$TEST_ROOT/etc/sing-box
TEST_LIB=$TEST_ROOT/lib
TEST_BIN=$TEST_ROOT/bin
mkdir -p "$TEST_HOME/conf.d" "$TEST_HOME/nodes" "$TEST_HOME/certs" "$TEST_HOME/backups" "$TEST_LIB" "$TEST_BIN"
cp "$REPO_DIR"/lib/*.sh "$TEST_LIB/"

cat >"$TEST_LIB/platform.sh" <<'EOF'
#!/bin/sh
detect_platform() { SB_PLATFORM=test; }
service_active() { return 0; }
service_enabled() { return 0; }
service_start() { return 0; }
service_stop() { return 0; }
service_restart() { return 0; }
service_enable() { return 0; }
service_disable() { return 0; }
service_status() { :; }
service_logs() { :; }
EOF

cat >"$TEST_BIN/sing-box" <<'EOF'
#!/bin/sh
printf '%s\n' 'sing-box version 1.12.0'
EOF
chmod +x "$TEST_BIN/sing-box"

printf '%s\n' '{"log":{"level":"error"}}' >"$TEST_HOME/config.json"
printf '%s\n' '{"schema":1,"manager_version":"test","server_address":"203.0.113.10"}' >"$TEST_HOME/manager.json"

run_menu() {
  SB_HOME=$TEST_HOME SB_LIB_DIR=$TEST_LIB SB_LOCK_FILE=$TEST_ROOT/menu.lock SB_PATH=$TEST_BIN:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin sh "$REPO_DIR/sb"
}

main_output=$TEST_ROOT/main-output.txt
printf '%s\n' 0 | run_menu >"$main_output"
grep -F 'sb · sing-box 管理器' "$main_output" >/dev/null
grep -F '【节点管理】' "$main_output" >/dev/null
grep -F '【服务与维护】' "$main_output" >/dev/null
grep -F '【网络工具】' "$main_output" >/dev/null
grep -F 'IPv6/NAT 节点' "$main_output" >/dev/null
grep -F '[18] 删除全部节点' "$main_output" >/dev/null
grep -F '[19] 卸载管理器' "$main_output" >/dev/null
grep -F '请选择操作 [0-20]:' "$main_output" >/dev/null
if grep -q "$(printf '\033')" "$main_output"; then
  printf '%s\n' 'Expected non-interactive menu output without ANSI escape codes.' >&2
  exit 1
fi

uninstall_output=$TEST_ROOT/uninstall-output.txt
printf '%s\n' 19 0 0 | run_menu >"$uninstall_output"
grep -F '卸载 sb 管理器：' "$uninstall_output" >/dev/null
grep -F '卸载管理器，保留节点、证书、备份与核心' "$uninstall_output" >/dev/null
grep -F '彻底卸载：删除管理器、全部数据与 sing-box 核心' "$uninstall_output" >/dev/null

forward_output=$TEST_ROOT/forward-output.txt
printf '%s\n' 17 0 0 | run_menu >"$forward_output"
grep -F '【动态端口转发】' "$forward_output" >/dev/null
grep -F '[9] 删除全部转发' "$forward_output" >/dev/null
grep -F '请选择操作 [0-9]:' "$forward_output" >/dev/null
if grep -F '按 Enter 返回主菜单' "$forward_output" >/dev/null; then
  printf '%s\n' 'Expected non-interactive forwarding return without a pause prompt.' >&2
  exit 1
fi

printf '%s\n' 'Interactive menu layout test passed.'

# Exercise menu dispatch without installing packages, binding ports or changing rules.
mkdir -p "$TEST_HOME/forwards"
cat >>"$TEST_LIB/forward.sh" <<'EOF'
command_forward() { printf '%s\n' "$*" >>"$FW_CALLS"; }
EOF
cat >"$TEST_BIN/ip" <<'EOF'
#!/bin/sh
case "$1" in
  -4) echo '    inet 10.0.0.5/24 scope global eth0' ;;
  -6) cat "$FW_ADDRS" ;;
esac
EOF
chmod +x "$TEST_BIN/ip"
cat >>"$TEST_LIB/forward.sh" <<'EOF'
detect_egress_public_ipv6() { printf '%s' "${TEST_EGRESS:-}"; }
EOF
export TEST_EGRESS=2400:abcd::10
export FW_CALLS="$TEST_ROOT/calls" FW_ADDRS="$TEST_ROOT/addresses"
printf '%s\n' '    inet6 fd00::5/64 scope global' \
  '    inet6 2001:db8::1/64 scope global tentative' \
  '    inet6 2001:db8::8/64 scope global temporary' \
  '    inet6 2001:db8::5/64 scope global' >"$FW_ADDRS"

test_create() {
  : >"$FW_CALLS"
  printf '%s\n' 17 1 demo "$@" 32000 exit.example 33000 both 0 0 | run_menu >"$TEST_ROOT/pick" 2>&1
}
check_create() {
  grep -Fx "add --listen-address $1 --listen-port 32000 --target-host exit.example --protocol both --name demo --target-port 33000" "$FW_CALLS" >/dev/null
}
test_create 1; check_create 0.0.0.0
grep -F '10.0.0.5' "$TEST_ROOT/pick" >/dev/null
test_create ''; check_create 0.0.0.0
test_create 2; check_create 2001:db8::5
printf '%s\n' '    inet6 fd00::5/64 scope global' >"$FW_ADDRS"
test_nat() {
  : >"$FW_CALLS"
  printf '%s\n' 17 1 demo "$1" 32000 "$2" "$3" exit.example 33000 both 0 0 | run_menu >"$TEST_ROOT/pick" 2>&1
}
test_nat 2 '' ''
grep -Fx 'add --listen-address fd00::5 --listen-port 32000 --target-host exit.example --protocol both --name demo --target-port 33000 --public-address 2400:abcd::10 --public-port 32000' "$FW_CALLS" >/dev/null
test_nat 4 2400:abcd::20 32001
grep -F -- '--public-address 2400:abcd::20 --public-port 32001' "$FW_CALLS" >/dev/null
TEST_EGRESS=fd00::7 test_nat 2 2400:abcd::30 32002
grep -F '未探测到公网 IPv6' "$TEST_ROOT/pick" >/dev/null
grep -F -- '--public-address 2400:abcd::30 --public-port 32002' "$FW_CALLS" >/dev/null
: >"$FW_CALLS"
printf '%s\n' 17 1 demo 2 32000 fd00::5 0 0 0 | run_menu >"$TEST_ROOT/pick" 2>&1
[ ! -s "$FW_CALLS" ]
grep -F '不能使用内网地址' "$TEST_ROOT/pick" >/dev/null
: >"$FW_ADDRS"
: >"$FW_CALLS"
printf '%s\n' 17 1 demo 2 0 0 0 | run_menu >"$TEST_ROOT/pick" 2>&1
[ ! -s "$FW_CALLS" ]
grep -F '未检测到可绑定的本机 IPv6' "$TEST_ROOT/pick" >/dev/null
test_create 2 3 '[2001:db8::9]'; check_create 2001:db8::9
printf '%s\n' '{"name":"demo","listen_address":"fd00::9","listen_port":32000,"target":{"host":"exit.example","port":33000},"protocols":["tcp","udp"]}' >"$TEST_HOME/forwards/demo.json"
: >"$FW_CALLS"
printf '%s\n' 17 3 1 '' '' '' '' '' 0 0 | run_menu >/dev/null
[ ! -s "$FW_CALLS" ]
printf '%s\n' 17 3 1 1 '' '' '' '' 0 0 | run_menu >/dev/null
grep -Fx 'change demo --listen-address 0.0.0.0' "$FW_CALLS" >/dev/null
printf '%s\n' 'Forward family selection: defaults, IPv4, IPv6, ULA, manual, cancel and edit passed.'

jq '.public={address:"2400:abcd::20",port:32001}' "$TEST_HOME/forwards/demo.json" >"$TEST_ROOT/mapped.json"
mv "$TEST_ROOT/mapped.json" "$TEST_HOME/forwards/demo.json"
printf '%s\n' '    inet6 fd00::9/64 scope global' >"$FW_ADDRS"
: >"$FW_CALLS"
printf '%s\n' 17 3 1 2 '' '' '' '' '' '' 0 0 | run_menu >/dev/null
grep -Fx 'change demo --listen-address fd00::9 --public-address 2400:abcd::20 --public-port 32001' "$FW_CALLS" >/dev/null
: >"$FW_CALLS"
printf '%s\n' 17 3 1 1 '' '' '' '' 0 0 | run_menu >/dev/null
grep -Fx 'change demo --listen-address 0.0.0.0 --clear-public' "$FW_CALLS" >/dev/null
