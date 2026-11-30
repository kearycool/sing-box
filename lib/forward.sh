#!/bin/sh

SB_FORWARD_CHAIN_DNAT=SB_DNAT
SB_FORWARD_CHAIN_SNAT=SB_SNAT
SB_FORWARD_CHAIN_FILTER=SB_FORWARD
SB_FORWARD_SYNC_LOCK=${SB_FORWARD_SYNC_LOCK:-/run/lock/sb-forward-sync.lock}
SB_FORWARD_SYSCTL_FILE=${SB_FORWARD_SYSCTL_FILE:-/etc/sysctl.d/99-sb-forward.conf}
SB_FORWARD_BACKEND=${SB_FORWARD_BACKEND:-auto}
SB_FORWARD_SYSTEMD_DIR=${SB_FORWARD_SYSTEMD_DIR:-/etc/systemd/system}
SB_FORWARD_OPENRC_DIR=${SB_FORWARD_OPENRC_DIR:-/etc/init.d}
SB_FORWARD_RUNTIME_DIR=${SB_FORWARD_RUNTIME_DIR:-$SB_HOME/forward-runtime}
SB_FORWARD_SOCAT_PREFIX=${SB_FORWARD_SOCAT_PREFIX:-sb-forward-socat-}

forward_install_iptables_tools() {
  forward_missing=
  for forward_command in iptables iptables-save iptables-restore; do
    command -v "$forward_command" >/dev/null 2>&1 || forward_missing="$forward_missing $forward_command"
  done
  [ -z "$forward_missing" ] && return 0

  info "正在安装端口转发所需工具:${forward_missing}"
  if [ "$SB_PLATFORM" = alpine ]; then
    apk add --no-cache --quiet iptables
  else
    export DEBIAN_FRONTEND=noninteractive
    forward_log=$(mktemp /tmp/sb-forward-packages.XXXXXX)
    if ! apt-get update -qq >"$forward_log" 2>&1 || ! apt-get install -y --no-install-recommends -qq iptables >>"$forward_log" 2>&1; then
      cat "$forward_log" >&2
      rm -f "$forward_log"
      return 1
    fi
    rm -f "$forward_log"
  fi
}

forward_install_socat_tool() {
  command -v socat >/dev/null 2>&1 && return 0
  info '正在安装 socat 用户态中继'
  if [ "$SB_PLATFORM" = alpine ]; then
    apk add --no-cache --quiet socat
  else
    export DEBIAN_FRONTEND=noninteractive
    forward_log=$(mktemp /tmp/sb-forward-socat.XXXXXX)
    if ! apt-get update -qq >"$forward_log" 2>&1 || ! apt-get install -y --no-install-recommends -qq socat >>"$forward_log" 2>&1; then
      cat "$forward_log" >&2
      rm -f "$forward_log"
      return 1
    fi
    rm -f "$forward_log"
  fi
}

forward_config_file() {
  printf '%s/%s.json\n' "$SB_FORWARD_DIR" "$1"
}

forward_list_names() {
  find "$SB_FORWARD_DIR" -maxdepth 1 -type f -name '*.json' -print 2>/dev/null \
    | sed 's|.*/||; s/\.json$//' | sort
}

forward_resolve_ipv4() {
  fw_resolve_host=$1
  if is_ipv4 "$fw_resolve_host"; then
    printf '%s\n' "$fw_resolve_host"
    return 0
  fi
  fw_resolved=$(getent ahostsv4 "$fw_resolve_host" 2>/dev/null \
    | awk '$1 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ {print $1; exit}')
  if [ -z "$fw_resolved" ]; then
    # BusyBox getent may not implement ahostsv4; still accept A records only.
    fw_resolved=$(getent hosts "$fw_resolve_host" 2>/dev/null \
      | awk '$1 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ {print $1; exit}')
  fi
  [ -n "$fw_resolved" ] && is_ipv4 "$fw_resolved" || return 1
  printf '%s\n' "$fw_resolved"
}

forward_protocols_json() {
  case "$1" in
    tcp) printf '["tcp"]\n' ;;
    udp) printf '["udp"]\n' ;;
    both) printf '["tcp","udp"]\n' ;;
    *) return 1 ;;
  esac
}

forward_port_conflicts() {
  fw_conflict_port=$1
  fw_conflict_protocol=$2
  fw_conflict_except=${3:-}
  for fw_conflict_file in "$SB_FORWARD_DIR"/*.json; do
    [ -f "$fw_conflict_file" ] || continue
    [ "$(jq -r '.name' "$fw_conflict_file")" = "$fw_conflict_except" ] && continue
    [ "$(jq -r '.listen_port' "$fw_conflict_file")" = "$fw_conflict_port" ] || continue
    jq -e --arg protocol "$fw_conflict_protocol" '.protocols | index($protocol) != null' "$fw_conflict_file" >/dev/null && return 0
  done
  return 1
}

forward_iptables_usable() {
  command -v iptables >/dev/null 2>&1 || return 1
  command -v iptables-save >/dev/null 2>&1 || return 1
  command -v iptables-restore >/dev/null 2>&1 || return 1
  iptables-save >/dev/null 2>&1
}

forward_has_ipv4_rules() {
  for fw_family_file in "$SB_FORWARD_DIR"/*.json; do
    [ -f "$fw_family_file" ] || continue
    [ "$(jq -r 'if has("enabled") then .enabled else true end' "$fw_family_file")" != false ] || continue
    fw_family_address=$(jq -r '.listen_address // "0.0.0.0"' "$fw_family_file")
    is_ipv6 "$fw_family_address" || return 0
  done
  return 1
}

forward_has_ipv6_rules() {
  for fw_family_file in "$SB_FORWARD_DIR"/*.json; do
    [ -f "$fw_family_file" ] || continue
    [ "$(jq -r 'if has("enabled") then .enabled else true end' "$fw_family_file")" != false ] || continue
    fw_family_address=$(jq -r '.listen_address // "0.0.0.0"' "$fw_family_file")
    if is_ipv6 "$fw_family_address"; then return 0; fi
  done
  return 1
}

forward_normalize_listen() {
  case "$1" in
    \[*\]) fw_normalized=${1#\[}; printf '%s\n' "${fw_normalized%\]}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

forward_validate_listen() {
  # IPv4 DNAT historically applies to every local address; retain that contract.
  [ "$1" != 0.0.0.0 ] || return 0
  is_ipv6 "$1" || return 1
  case "$1" in *:::*) return 1 ;; :*) case "$1" in ::*) ;; *) return 1 ;; esac ;; esac
  case "$1" in *:) case "$1" in *::) ;; *) return 1 ;; esac ;; esac
  fw_address_tail=${1#*::}
  case "$fw_address_tail" in *::*) return 1 ;; esac
}

# Inspect interface addresses, not an external IP echo: a NAT egress address
# is not necessarily assigned locally and cannot be used for bind().
forward_local_address() {
  case "$1" in 4) fw_inet=inet ;; 6) fw_inet=inet6 ;; *) return 1 ;; esac
  ip "-$1" addr show scope global 2>/dev/null | awk -v family="$fw_inet" '
    /(^|[[:space:]])(tentative|dadfailed|deprecated)([[:space:]]|$)/ { next }
    {
      for (i=1; i<NF; i++) if ($i == family) {
        split($(i+1), a, "/")
        if (family == "inet") { best=a[1]; exit }
        addr=tolower(a[1])
        if (addr ~ /^[23]/) {
          if ($0 !~ /[[:space:]]temporary([[:space:]]|$)/) { best=a[1]; exit }
          if (!temporary) temporary=a[1]
        } else if (!ula && addr ~ /^f[cd]/) ula=a[1]
      }
    }
    END { if (best) print best; else if (temporary) print temporary; else if (ula) print ula }'
}

forward_effective_listen() {
  fw_effective_address=$1
  if [ "$fw_effective_address" = :: ] && [ "$2" != tcp ]; then
    fw_effective_address=$(forward_local_address 6)
    [ -n "$fw_effective_address" ] && forward_validate_listen "$fw_effective_address" || {
      warn 'UDP 转发需要本机具体 IPv6；自动检测失败，请用 --listen-address 手动指定'
      return 1
    }
    warn "UDP 中继为避免双栈监听，将 :: 解析为本机 IPv6: $fw_effective_address"
  fi
  printf '%s\n' "$fw_effective_address"
}

# The provider endpoint is display metadata, never a local bind or a relay target.
forward_public_v6() {
  case "$1" in
    *[!0-9a-fA-F:]*|2001:[dD][bB]8:*|2001:0[dD][bB]8:*) return 1 ;;
    [23]???:*) forward_validate_listen "$1" ;;
    *) return 1 ;;
  esac
}

forward_validate_mapping() {
  if [ -z "$2" ] && [ -z "$3" ]; then return 0; fi
  is_ipv6 "$1" && forward_public_v6 "$2" && validate_port "$3"
}

forward_validate_target() {
  validate_host "$1" && ! is_ipv6 "$1"
}

forward_socat_usable() {
  command -v socat >/dev/null 2>&1 || return 1
  if [ "$SB_PLATFORM" = alpine ]; then
    command -v rc-service >/dev/null 2>&1 && command -v rc-update >/dev/null 2>&1
  else
    [ "$SB_PLATFORM" = systemd ] || return 1
    command -v systemctl >/dev/null 2>&1 || return 1
    systemctl show-environment 8>&- 9>&- >/dev/null 2>&1
  fi
}

forward_select_backend() {
  # No active rules still requires removing stale managed relay services.
  if ! forward_has_ipv4_rules && ! forward_has_ipv6_rules; then
    if forward_iptables_usable; then printf 'iptables\n'; return 0; fi
    if forward_socat_usable; then printf 'socat\n'; return 0; fi
    warn '没有可用后端清理旧转发规则'
    return 1
  fi
  if ! forward_has_ipv4_rules && forward_has_ipv6_rules; then
    forward_socat_usable || { warn 'IPv6 → IPv4 转发需要 socat 和可用的 systemd/OpenRC'; return 1; }
    printf 'socat\n'
    return 0
  fi
  case "$SB_FORWARD_BACKEND" in
    iptables)
      forward_iptables_usable || { warn 'iptables 后端不可用'; return 1; }
      printf 'iptables\n'
      ;;
    socat)
      forward_socat_usable || { warn 'socat 后端需要 socat 和可用的 systemd/OpenRC'; return 1; }
      printf 'socat\n'
      ;;
    auto)
      if forward_iptables_usable; then
        printf 'iptables\n'
        return 0
      fi
      fw_backend_error=$(mktemp /tmp/sb-forward-backend.XXXXXX) || return 1
      iptables-save >/dev/null 2>"$fw_backend_error" || true
      if grep -Eqi 'permission denied|operation not permitted|you must be root|could not fetch rule set generation id' "$fw_backend_error"; then
        rm -f "$fw_backend_error"
        forward_socat_usable || { warn '容器未授予 iptables 权限，且 socat 用户态中继不可用'; return 1; }
        printf 'socat\n'
        return 0
      fi
      if [ -s "$fw_backend_error" ]; then
        fw_backend_message=$(tr '\n' ' ' <"$fw_backend_error")
        warn "iptables 不可用: $fw_backend_message"
      else
        warn 'iptables 不可用'
      fi
      rm -f "$fw_backend_error"
      return 1
      ;;
    *) warn '端口转发后端必须是 auto、iptables 或 socat'; return 1 ;;
  esac
}

forward_socat_unit_name() {
  fw_socat_unit_id=$(printf '%s' "$1:$2" | sha256sum | awk '{print substr($1, 1, 16)}')
  printf '%s%s.service\n' "$SB_FORWARD_SOCAT_PREFIX" "$fw_socat_unit_id"
}

forward_socat_service_dir() {
  if [ "$SB_PLATFORM" = alpine ]; then printf '%s\n' "$SB_FORWARD_OPENRC_DIR"; else printf '%s\n' "$SB_FORWARD_SYSTEMD_DIR"; fi
}

forward_socat_service_file() {
  if [ "$SB_PLATFORM" = alpine ]; then printf '%s\n' "${1%.service}"; else printf '%s\n' "$1"; fi
}

forward_socat_service_active() {
  if [ "$SB_PLATFORM" = alpine ]; then rc-service "${1%.service}" status 8>&- 9>&- >/dev/null 2>&1; else systemctl is-active --quiet "$1" 8>&- 9>&-; fi
}

forward_socat_service_enabled() {
  if [ "$SB_PLATFORM" = alpine ]; then
    rc-update show default 8>&- 9>&- | awk -v name="${1%.service}" '$1 == name { found=1 } END { exit !found }'
  else
    systemctl is-enabled --quiet "$1" 8>&- 9>&-
  fi
}

forward_socat_service_enable() {
  if [ "$SB_PLATFORM" = alpine ]; then rc-update add "${1%.service}" default 8>&- 9>&-; else systemctl enable "$1" 8>&- 9>&-; fi
}

forward_socat_service_disable() {
  if [ "$SB_PLATFORM" = alpine ]; then rc-update del "${1%.service}" default 8>&- 9>&-; else systemctl disable "$1" 8>&- 9>&-; fi
}

forward_socat_service_action() {
  fw_service_action=$1; fw_service_unit=$2
  if [ "$SB_PLATFORM" = alpine ]; then rc-service "${fw_service_unit%.service}" "$fw_service_action" 8>&- 9>&-; else systemctl "$fw_service_action" "$fw_service_unit" 8>&- 9>&-; fi
}

forward_socat_reload() {
  [ "$SB_PLATFORM" = alpine ] || systemctl daemon-reload 8>&- 9>&-
}

forward_socat_write_unit() {
  fw_socat_config=$1
  fw_socat_ip=$2
  fw_socat_protocol=$3
  fw_socat_output=$4
  fw_socat_name=$(jq -r '.name' "$fw_socat_config")
  fw_socat_listen=$(jq -r '.listen_port' "$fw_socat_config")
  fw_socat_bind=$(jq -r '.listen_address // "0.0.0.0"' "$fw_socat_config")
  fw_socat_target=$(jq -r '.target.port' "$fw_socat_config")
  fw_socat_family=4; fw_socat_bind_option=
  if is_ipv6 "$fw_socat_bind"; then
    fw_socat_family=6
    fw_socat_bind_option=",bind=[$fw_socat_bind],ipv6only=1"
  fi
  fw_socat_options=
  fw_socat_command=/usr/bin/socat
  fw_socat_config_hash=none
  case "$fw_socat_protocol" in
    tcp) fw_socat_listen_address="TCP$fw_socat_family-LISTEN:$fw_socat_listen,reuseaddr,fork$fw_socat_bind_option"; fw_socat_target_address="TCP4:$fw_socat_ip:$fw_socat_target" ;;
    udp)
      fw_socat_options='-T 120 '
      fw_socat_listen_address="UDP4-RECVFROM:$fw_socat_listen,reuseaddr,fork"
      fw_socat_target_address="UDP4-SENDTO:$fw_socat_ip:$fw_socat_target"
      ;;
    *) return 1 ;;
  esac
  if [ "$fw_socat_family" = 6 ] && [ "$fw_socat_protocol" = udp ]; then
    # A direct inbound preserves per-client UDP mappings; RECVFROM,fork does not.
    [ "$fw_socat_bind" != :: ] || { warn 'IPv6 UDP 中继必须绑定具体本机 IPv6，不能使用双栈通配监听'; return 1; }
    fw_socat_command=$(command -v sing-box) || return 1
    fw_udp_runtime_name="$(forward_socat_unit_name "$fw_socat_name" udp)".json
    fw_udp_candidate="$(dirname "$fw_socat_output")/$fw_udp_runtime_name"
    jq -n --arg listen "$fw_socat_bind" --arg ip "$fw_socat_ip" --argjson port "$fw_socat_listen" --argjson target "$fw_socat_target" '
      {log:{level:"error"},inbounds:[{type:"direct",tag:"relay",listen:$listen,listen_port:$port,
       network:"udp",override_address:$ip,override_port:$target,udp_timeout:"2m"}],
       outbounds:[{type:"direct",tag:"exit"}],route:{final:"exit"}}' >"$fw_udp_candidate" || return 1
    "$fw_socat_command" check -c "$fw_udp_candidate" || return 1
    fw_socat_config_hash=$(sha256sum "$fw_udp_candidate" | awk '{print $1}')
    fw_socat_options="run -c $SB_FORWARD_RUNTIME_DIR/$fw_udp_runtime_name"
    fw_socat_listen_address=; fw_socat_target_address=
  fi
  if [ "$SB_PLATFORM" = alpine ]; then
    cat >"$fw_socat_output" <<EOF
#!/sbin/openrc-run
# Runtime config sha256: $fw_socat_config_hash
description="sb $fw_socat_protocol relay $fw_socat_name"
supervisor="supervise-daemon"
command="$fw_socat_command"
command_args="$fw_socat_options$fw_socat_listen_address $fw_socat_target_address"
respawn_delay=2
respawn_max=5
respawn_period=60
output_log="/var/log/\${RC_SVCNAME}.log"
error_log="/var/log/\${RC_SVCNAME}.log"
depend() { need net; }
# The supervisor can be alive while its child has already failed to bind.
start_post() {
  sleep 1
  relay_pid=\$(service_get_value child_pid)
  case "\$relay_pid" in
    ''|*[!0-9]*) supervise_stop; eerror "Relay child did not start"; return 1 ;;
  esac
  relay_state=\$(awk '{print \$3}' "/proc/\$relay_pid/stat" 2>/dev/null)
  case "\$relay_state" in
    ''|Z) supervise_stop; eerror "Relay child exited during startup"; return 1 ;;
  esac
}
EOF
    chmod 0755 "$fw_socat_output"
    return 0
  fi
  cat >"$fw_socat_output" <<EOF
# Runtime config sha256: $fw_socat_config_hash
[Unit]
Description=sb relay $fw_socat_protocol relay $fw_socat_name
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=$fw_socat_command $fw_socat_options$fw_socat_listen_address $fw_socat_target_address
Restart=on-failure
RestartSec=2
KillMode=control-group

[Install]
WantedBy=multi-user.target
EOF
  chmod 0644 "$fw_socat_output"
}

forward_socat_backup_units() {
  fw_socat_backup_dir=$1/socat-backup
  fw_socat_dir=$(forward_socat_service_dir)
  install -d -m 0700 "$fw_socat_backup_dir"
  install -d -m 0700 "$1/runtime-backup" || return 1
  for fw_runtime_existing in "$SB_FORWARD_RUNTIME_DIR"/"$SB_FORWARD_SOCAT_PREFIX"*.json; do
    [ -f "$fw_runtime_existing" ] || continue
    cp -p "$fw_runtime_existing" "$1/runtime-backup/" || return 1
  done
  : >"$1/socat-state"
  for fw_socat_existing in "$fw_socat_dir"/"$SB_FORWARD_SOCAT_PREFIX"*; do
    [ -f "$fw_socat_existing" ] || continue
    fw_socat_unit=${fw_socat_existing##*/}
    cp -p "$fw_socat_existing" "$fw_socat_backup_dir/$fw_socat_unit" || return 1
    fw_socat_active=0; fw_socat_enabled=0
    if forward_socat_service_active "$fw_socat_unit"; then fw_socat_active=1; fi
    if forward_socat_service_enabled "$fw_socat_unit"; then fw_socat_enabled=1; fi
    printf '%s|%s|%s\n' "$fw_socat_unit" "$fw_socat_active" "$fw_socat_enabled" >>"$1/socat-state"
  done
}

forward_socat_clear_all() {
  fw_socat_cleared=0
  fw_socat_dir=$(forward_socat_service_dir)
  for fw_socat_existing in "$fw_socat_dir"/"$SB_FORWARD_SOCAT_PREFIX"*; do
    [ -f "$fw_socat_existing" ] || continue
    fw_socat_unit=${fw_socat_existing##*/}
    if forward_socat_service_active "$fw_socat_unit"; then forward_socat_service_action stop "$fw_socat_unit" || return 1; fi
    if forward_socat_service_enabled "$fw_socat_unit"; then forward_socat_service_disable "$fw_socat_unit" || return 1; fi
    rm -f "$fw_socat_existing" || return 1
    fw_socat_cleared=1
  done
  for fw_runtime_existing in "$SB_FORWARD_RUNTIME_DIR"/"$SB_FORWARD_SOCAT_PREFIX"*.json; do
    [ ! -f "$fw_runtime_existing" ] || rm -f "$fw_runtime_existing" || return 1
  done
  [ "$fw_socat_cleared" -eq 0 ] || forward_socat_reload
}

forward_socat_restore() {
  fw_socat_restore_work=$1
  [ -f "$fw_socat_restore_work/socat-touched" ] || return 0
  fw_socat_restore_dir=$(forward_socat_service_dir)
  forward_socat_clear_all || return 1
  install -d -m 0700 "$SB_FORWARD_RUNTIME_DIR" || return 1
  for fw_runtime_backup in "$fw_socat_restore_work/runtime-backup"/*.json; do
    [ -f "$fw_runtime_backup" ] || continue
    cp -p "$fw_runtime_backup" "$SB_FORWARD_RUNTIME_DIR/" || return 1
  done
  for fw_socat_backup in "$fw_socat_restore_work/socat-backup"/*; do
    [ -f "$fw_socat_backup" ] || continue
    cp -p "$fw_socat_backup" "$fw_socat_restore_dir/${fw_socat_backup##*/}" || return 1
  done
  forward_socat_reload || return 1
  while IFS='|' read -r fw_restore_unit fw_restore_active fw_restore_enabled; do
    [ -n "$fw_restore_unit" ] || continue
    if [ "$fw_restore_enabled" = 1 ]; then forward_socat_service_enable "$fw_restore_unit" || return 1; fi
    if [ "$fw_restore_active" = 1 ]; then
      forward_socat_service_action start "$fw_restore_unit" || return 1
      sleep 1
      forward_socat_service_active "$fw_restore_unit" || return 1
    fi
  done <"$fw_socat_restore_work/socat-state"
}

forward_socat_reconcile_plan() {
  fw_socat_plan=$1
  fw_socat_work=$2
  fw_socat_dir=$(forward_socat_service_dir)
  if [ ! -s "$fw_socat_plan" ] && [ -z "$(find "$fw_socat_dir" "$SB_FORWARD_RUNTIME_DIR" -maxdepth 1 -type f -name "$SB_FORWARD_SOCAT_PREFIX*" -print 2>/dev/null)" ]; then return 0; fi
  install -d -m 0755 "$fw_socat_dir" || return 1
  fw_socat_desired=$fw_socat_work/socat-desired
  install -d -m 0700 "$fw_socat_desired" || return 1
  fw_socat_units=$fw_socat_work/socat-units
  : >"$fw_socat_units" || return 1
  while IFS='|' read -r fw_socat_config fw_socat_ip; do
    [ -n "$fw_socat_config" ] || continue
    fw_socat_name=$(jq -r '.name' "$fw_socat_config")
    for fw_socat_protocol in $(jq -r '.protocols[]' "$fw_socat_config"); do
      fw_socat_unit=$(forward_socat_service_file "$(forward_socat_unit_name "$fw_socat_name" "$fw_socat_protocol")") || return 1
      forward_socat_write_unit "$fw_socat_config" "$fw_socat_ip" "$fw_socat_protocol" "$fw_socat_desired/$fw_socat_unit" || return 1
      if [ -f "$fw_socat_dir/$fw_socat_unit" ] && cmp -s "$fw_socat_desired/$fw_socat_unit" "$fw_socat_dir/$fw_socat_unit"; then
        printf '%s|unchanged\n' "$fw_socat_unit" >>"$fw_socat_units"
      else
        cp -p "$fw_socat_desired/$fw_socat_unit" "$fw_socat_dir/$fw_socat_unit" || return 1
        printf '%s|changed\n' "$fw_socat_unit" >>"$fw_socat_units"
      fi
    done
  done <"$fw_socat_plan"
  install -d -m 0700 "$SB_FORWARD_RUNTIME_DIR" || return 1
  for fw_runtime_candidate in "$fw_socat_desired"/*.json; do
    [ -f "$fw_runtime_candidate" ] || continue
    cp -p "$fw_runtime_candidate" "$SB_FORWARD_RUNTIME_DIR/" || return 1
  done
  forward_socat_reload || return 1
  while IFS='|' read -r fw_socat_unit fw_socat_state; do
    [ -n "$fw_socat_unit" ] || continue
    forward_socat_service_enable "$fw_socat_unit" || return 1
    if [ "$fw_socat_state" = changed ]; then
      forward_socat_service_action restart "$fw_socat_unit" || return 1
    elif ! forward_socat_service_active "$fw_socat_unit"; then
      forward_socat_service_action start "$fw_socat_unit" || return 1
    fi
    if [ "$fw_socat_state" = changed ]; then
      # systemd Type=simple may report active before a bind failure is logged.
      sleep 1
    fi
    forward_socat_service_active "$fw_socat_unit" || return 1
  done <"$fw_socat_units"
  for fw_socat_existing in "$fw_socat_dir"/"$SB_FORWARD_SOCAT_PREFIX"*; do
    [ -f "$fw_socat_existing" ] || continue
    fw_socat_unit=${fw_socat_existing##*/}
    grep -Fq "$fw_socat_unit|" "$fw_socat_units" && continue
    if forward_socat_service_active "$fw_socat_unit"; then forward_socat_service_action stop "$fw_socat_unit" || return 1; fi
    if forward_socat_service_enabled "$fw_socat_unit"; then forward_socat_service_disable "$fw_socat_unit" || return 1; fi
    rm -f "$fw_socat_existing" || return 1
  done
  for fw_runtime_existing in "$SB_FORWARD_RUNTIME_DIR"/"$SB_FORWARD_SOCAT_PREFIX"*.json; do
    [ -f "$fw_runtime_existing" ] || continue
    [ -f "$fw_socat_desired/${fw_runtime_existing##*/}" ] || rm -f "$fw_runtime_existing" || return 1
  done
  forward_socat_reload
}

forward_ensure_chains() {
  iptables -t nat -N "$SB_FORWARD_CHAIN_DNAT" 2>/dev/null || true
  iptables -t nat -N "$SB_FORWARD_CHAIN_SNAT" 2>/dev/null || true
  iptables -N "$SB_FORWARD_CHAIN_FILTER" 2>/dev/null || true
  iptables -t nat -C PREROUTING -j "$SB_FORWARD_CHAIN_DNAT" 2>/dev/null || iptables -t nat -I PREROUTING 1 -j "$SB_FORWARD_CHAIN_DNAT"
  iptables -t nat -C POSTROUTING -j "$SB_FORWARD_CHAIN_SNAT" 2>/dev/null || iptables -t nat -I POSTROUTING 1 -j "$SB_FORWARD_CHAIN_SNAT"
  iptables -C FORWARD -j "$SB_FORWARD_CHAIN_FILTER" 2>/dev/null || iptables -I FORWARD 1 -j "$SB_FORWARD_CHAIN_FILTER"
}

forward_apply_plan() {
  fw_plan_file=$1
  forward_ensure_chains || return 1
  iptables -t nat -F "$SB_FORWARD_CHAIN_DNAT" || return 1
  iptables -t nat -F "$SB_FORWARD_CHAIN_SNAT" || return 1
  iptables -F "$SB_FORWARD_CHAIN_FILTER" || return 1

  while IFS='|' read -r fw_plan_config fw_plan_ip; do
    [ -n "$fw_plan_config" ] || continue
    fw_plan_listen=$(jq -r '.listen_port' "$fw_plan_config")
    fw_plan_target=$(jq -r '.target.port' "$fw_plan_config")
    for fw_plan_protocol in $(jq -r '.protocols[]' "$fw_plan_config"); do
      iptables -t nat -A "$SB_FORWARD_CHAIN_DNAT" -p "$fw_plan_protocol" --dport "$fw_plan_listen" -j DNAT --to-destination "$fw_plan_ip:$fw_plan_target" || return 1
      iptables -t nat -A "$SB_FORWARD_CHAIN_SNAT" -p "$fw_plan_protocol" -d "$fw_plan_ip" --dport "$fw_plan_target" -j MASQUERADE || return 1
      iptables -A "$SB_FORWARD_CHAIN_FILTER" -p "$fw_plan_protocol" -d "$fw_plan_ip" --dport "$fw_plan_target" -m conntrack --ctstate NEW,ESTABLISHED,RELATED -j ACCEPT || return 1
      iptables -A "$SB_FORWARD_CHAIN_FILTER" -p "$fw_plan_protocol" -s "$fw_plan_ip" --sport "$fw_plan_target" -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT || return 1
    done
  done <"$fw_plan_file"
}

forward_enable_kernel() {
  install -d -m 0755 "$(dirname "$SB_FORWARD_SYSCTL_FILE")"
  printf 'net.ipv4.ip_forward=1\n' >"$SB_FORWARD_SYSCTL_FILE"
  sysctl -w net.ipv4.ip_forward=1 >/dev/null
}

forward_install_scheduler() {
  [ "${SB_FORWARD_SKIP_SCHEDULER:-0}" != 1 ] || return 0
  if [ "$SB_PLATFORM" = alpine ]; then
    install -d -m 0755 /etc/periodic /etc/init.d
    fw_cron_line='*/5 * * * * /usr/local/bin/sb forward sync --quiet >/dev/null 2>&1'
    touch /etc/crontabs/root
    grep -Fqx "$fw_cron_line" /etc/crontabs/root || printf '%s\n' "$fw_cron_line" >>/etc/crontabs/root
    cat >/etc/init.d/sb-forward <<'EOF'
#!/sbin/openrc-run
description="Restore sb dynamic port forwarding"
depend() { need net; after firewall; }
start() {
  ebegin "Applying sb port forwarding rules"
  /usr/local/bin/sb forward sync --quiet
  eend $?
}
EOF
    chmod 0755 /etc/init.d/sb-forward
    rc-update add sb-forward default 9>&- >/dev/null 2>&1 || true
    rc-update add crond default 9>&- >/dev/null 2>&1 || true
    rc-service crond start 8>&- 9>&- >/dev/null 2>&1 || true
  else
    cat >/etc/systemd/system/sb-forward-sync.service <<'EOF'
[Unit]
Description=Synchronize sb dynamic port forwarding
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/sb forward sync --quiet
EOF
    cat >/etc/systemd/system/sb-forward-sync.timer <<'EOF'
[Unit]
Description=Refresh sb dynamic port forwarding every five minutes

[Timer]
OnBootSec=30s
OnUnitActiveSec=5min
AccuracySec=15s
Persistent=true

[Install]
WantedBy=timers.target
EOF
    systemctl daemon-reload 9>&-
    systemctl enable --now sb-forward-sync.timer 8>&- 9>&-
  fi
}

forward_remove_scheduler() {
  [ "${SB_FORWARD_SKIP_SCHEDULER:-0}" != 1 ] || return 0
  if [ "$SB_PLATFORM" = alpine ]; then
    fw_cron_line='*/5 * * * * /usr/local/bin/sb forward sync --quiet >/dev/null 2>&1'
    if [ -f /etc/crontabs/root ]; then
      grep -Fvx "$fw_cron_line" /etc/crontabs/root >/etc/crontabs/root.sb-tmp || true
      mv /etc/crontabs/root.sb-tmp /etc/crontabs/root
    fi
    rc-update del sb-forward default 9>&- >/dev/null 2>&1 || true
    rm -f /etc/init.d/sb-forward
  else
    systemctl disable --now sb-forward-sync.timer 9>&- >/dev/null 2>&1 || true
    rm -f /etc/systemd/system/sb-forward-sync.service /etc/systemd/system/sb-forward-sync.timer
    systemctl daemon-reload 9>&-
  fi
}

forward_clear_rules() {
  iptables -t nat -D PREROUTING -j "$SB_FORWARD_CHAIN_DNAT" 2>/dev/null || true
  iptables -t nat -D POSTROUTING -j "$SB_FORWARD_CHAIN_SNAT" 2>/dev/null || true
  iptables -D FORWARD -j "$SB_FORWARD_CHAIN_FILTER" 2>/dev/null || true
  iptables -t nat -F "$SB_FORWARD_CHAIN_DNAT" 2>/dev/null || true
  iptables -t nat -X "$SB_FORWARD_CHAIN_DNAT" 2>/dev/null || true
  iptables -t nat -F "$SB_FORWARD_CHAIN_SNAT" 2>/dev/null || true
  iptables -t nat -X "$SB_FORWARD_CHAIN_SNAT" 2>/dev/null || true
  iptables -F "$SB_FORWARD_CHAIN_FILTER" 2>/dev/null || true
  iptables -X "$SB_FORWARD_CHAIN_FILTER" 2>/dev/null || true
}

forward_require_sync_commands() {
  fw_require_backend=$1
  require_command getent
  require_command flock
  case "$fw_require_backend" in
    iptables)
      require_command iptables
      require_command iptables-save
      require_command iptables-restore
      require_command sysctl
      ;;
    socat)
      require_command socat
      require_command sha256sum
      if [ "$SB_PLATFORM" = alpine ]; then require_command rc-service; require_command rc-update; else require_command systemctl; fi
      ;;
    *) die '未知的端口转发后端' ;;
  esac
}

forward_acquire_sync_lock() {
  install -d -m 0755 /run/lock
  exec 8>"$SB_FORWARD_SYNC_LOCK"
  flock -n 8 && return 0
  exec 8>&-
  return 1
}

forward_release_sync_lock() {
  flock -u 8 2>/dev/null || true
  exec 8>&-
}

forward_restore_sync() {
  fw_restore_work=$1
  fw_restore_failed=0
  if [ -f "$fw_restore_work/iptables.save" ]; then
    iptables-restore <"$fw_restore_work/iptables.save" || fw_restore_failed=1
  fi
  forward_socat_restore "$fw_restore_work" || fw_restore_failed=1
  for fw_restore_config in "$fw_restore_work/metadata"/*.json; do
    [ -f "$fw_restore_config" ] || continue
    cp -p "$fw_restore_config" "$SB_FORWARD_DIR/${fw_restore_config##*/}" || fw_restore_failed=1
  done
  [ "$fw_restore_failed" -eq 0 ] || { warn '回滚未全部成功，请立即检查 sb forward status'; return 1; }
}

forward_sync_locked() {
  fw_quiet=$1
  fw_backend=$2
  install -d -m 0700 "$SB_FORWARD_DIR" || return 1
  fw_work=$(mktemp -d /tmp/sb-forward-sync.XXXXXX) || return 1
  fw_plan=$fw_work/plan
  fw_kernel_plan=$fw_work/kernel-plan
  fw_relay_plan=$fw_work/relay-plan
  mkdir "$fw_work/metadata" "$fw_work/updated" || { rm -rf "$fw_work"; return 1; }
  : >"$fw_plan"; : >"$fw_kernel_plan"; : >"$fw_relay_plan"
  for fw_config in "$SB_FORWARD_DIR"/*.json; do
    [ -f "$fw_config" ] || continue
    [ "$(jq -r 'if has("enabled") then .enabled else true end' "$fw_config")" != false ] || continue
    fw_host=$(jq -r '.target.host' "$fw_config")
    fw_listen_address=$(jq -r '.listen_address // "0.0.0.0"' "$fw_config")
    if ! forward_validate_listen "$fw_listen_address" || ! forward_validate_target "$fw_host"; then
      warn "转发地址无效: $fw_config"; rm -rf "$fw_work"; return 1
    fi
    fw_ip=$(forward_resolve_ipv4 "$fw_host" || true)
    if [ -z "$fw_ip" ]; then
      fw_ip=$(jq -r '.resolved_ip // empty' "$fw_config")
      [ -n "$fw_ip" ] && is_ipv4 "$fw_ip" || { warn "无法解析目标 IPv4 且没有有效历史 IP: $fw_host"; rm -rf "$fw_work"; return 1; }
      [ "$fw_quiet" -eq 1 ] || warn "DNS 解析失败，继续使用上次 IP: $fw_host -> $fw_ip"
    fi
    printf '%s|%s\n' "$fw_config" "$fw_ip" >>"$fw_plan"
    if [ "$fw_backend" = socat ] || is_ipv6 "$fw_listen_address"; then
      printf '%s|%s\n' "$fw_config" "$fw_ip" >>"$fw_relay_plan"
    else
      printf '%s|%s\n' "$fw_config" "$fw_ip" >>"$fw_kernel_plan"
    fi
    cp -p "$fw_config" "$fw_work/metadata/${fw_config##*/}" || { rm -rf "$fw_work"; return 1; }
    jq --arg ip "$fw_ip" --arg updated "$(timestamp)" '.resolved_ip=$ip | .updated_at=$updated' "$fw_config" >"$fw_work/updated/${fw_config##*/}" || { rm -rf "$fw_work"; return 1; }
  done

  # Snapshot both backends before either is modified. Legacy IPv4 stays on iptables.
  if ! forward_socat_backup_units "$fw_work"; then rm -rf "$fw_work"; return 1; fi
  if forward_iptables_usable; then
    iptables-save >"$fw_work/iptables.save" || { rm -rf "$fw_work"; return 1; }
  fi
  fw_apply_status=0
  if [ "$fw_backend" = iptables ]; then
    forward_enable_kernel && forward_apply_plan "$fw_kernel_plan" || fw_apply_status=1
  elif [ -f "$fw_work/iptables.save" ]; then
    # When the last IPv4 rule moves to a relay, remove its obsolete DNAT only.
    forward_clear_rules || fw_apply_status=1
  fi
  if [ "$fw_apply_status" -eq 0 ]; then
    : >"$fw_work/socat-touched"
    forward_socat_reconcile_plan "$fw_relay_plan" "$fw_work" || fw_apply_status=1
  fi
  if [ "$fw_apply_status" -eq 0 ]; then
    for fw_updated_config in "$fw_work/updated"/*.json; do
      [ -f "$fw_updated_config" ] || continue
      mv "$fw_updated_config" "$SB_FORWARD_DIR/${fw_updated_config##*/}" || { fw_apply_status=1; break; }
    done
  fi
  if [ "$fw_apply_status" -ne 0 ]; then
    forward_restore_sync "$fw_work" || { warn "保留恢复快照: $fw_work"; return 1; }
    rm -rf "$fw_work"
    warn '转发同步失败，已恢复原规则、服务与解析缓存'
    return 1
  fi
  rm -rf "$fw_work"
  [ "$fw_quiet" -eq 1 ] || info '端口转发规则已同步（IPv6 入口 TCP=socat、UDP=sing-box，目标 IPv4/A 记录）'
  return 0
}

forward_prepare_backend() {
  if forward_has_ipv4_rules; then
    forward_install_iptables_tools || return 1
  fi
  if forward_has_ipv6_rules || [ "$SB_FORWARD_BACKEND" = socat ]; then
    forward_install_socat_tool || return 1
  fi
  fw_prepared_backend=$(forward_select_backend || true)
  if [ -z "$fw_prepared_backend" ] && [ "$SB_FORWARD_BACKEND" = auto ]; then
    forward_install_socat_tool || return 1
    fw_prepared_backend=$(forward_select_backend || true)
  fi
  [ -n "$fw_prepared_backend" ] || { warn '无法选择可用的端口转发后端'; return 1; }
  forward_require_sync_commands "$fw_prepared_backend"
  if forward_has_ipv6_rules; then forward_socat_usable || return 1; fi
}

command_forward_sync() {
  forward_prepare_backend || return 1
  fw_backend=$fw_prepared_backend
  fw_quiet=0
  [ "${1:-}" != --quiet ] || fw_quiet=1
  if ! forward_acquire_sync_lock; then
    [ "$fw_quiet" -eq 1 ] && return 0
    warn '另一个端口转发同步任务正在运行'
    return 1
  fi
  fw_sync_status=0
  forward_sync_locked "$fw_quiet" "$fw_backend" || fw_sync_status=$?
  forward_release_sync_lock
  return "$fw_sync_status"
}

command_forward_add() {
  fw_name=; fw_listen=; fw_host=; fw_target=; fw_protocol=both; fw_listen_address=0.0.0.0; fw_public=; fw_external=
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --public-address) [ "$#" -ge 2 ] || die '--public-address 需要参数'; fw_public=$(forward_normalize_listen "$2"); shift 2 ;;
      --public-port) [ "$#" -ge 2 ] || die '--public-port 需要参数'; fw_external=$2; shift 2 ;;
      --listen-address) [ "$#" -ge 2 ] || die '--listen-address 需要参数'; fw_listen_address=$(forward_normalize_listen "$2"); shift 2 ;;
      --name) [ "$#" -ge 2 ] || die '--name 需要参数'; fw_name=$2; shift 2 ;;
      --listen-port|--port) [ "$#" -ge 2 ] || die '--listen-port 需要参数'; fw_listen=$2; shift 2 ;;
      --target-host) [ "$#" -ge 2 ] || die '--target-host 需要参数'; fw_host=$2; shift 2 ;;
      --target-port) [ "$#" -ge 2 ] || die '--target-port 需要参数'; fw_target=$2; shift 2 ;;
      --protocol) [ "$#" -ge 2 ] || die '--protocol 需要参数'; fw_protocol=$2; shift 2 ;;
      *) die "未知的端口转发参数: $1" ;;
    esac
  done
  [ -n "$fw_listen" ] || die '必须指定本机监听端口'
  [ -n "$fw_host" ] || die '必须指定目标域名或 IP'
  [ -n "$fw_target" ] || fw_target=$fw_listen
  [ -n "$fw_name" ] || fw_name="forward-$fw_listen"
  validate_name "$fw_name" || die '转发规则名称无效'
  validate_port "$fw_listen" || die '本机监听端口无效'
  validate_port "$fw_target" || die '目标端口无效'
  forward_validate_target "$fw_host" || die '目标必须是 IPv4 或具有 A 记录的域名'
  forward_validate_listen "$fw_listen_address" || die '监听地址必须是 0.0.0.0 或 IPv6'
  fw_protocols=$(forward_protocols_json "$fw_protocol") || die '协议必须是 tcp、udp 或 both'
  fw_listen_address=$(forward_effective_listen "$fw_listen_address" "$fw_protocol") || return 1
  if [ -n "$fw_public" ]; then fw_external=${fw_external:-$fw_listen}; fi
  forward_validate_mapping "$fw_listen_address" "$fw_public" "$fw_external" || die 'IPv6 公网入口或外部端口无效'
  [ ! -f "$(forward_config_file "$fw_name")" ] || die "转发规则已存在: $fw_name"
  port_in_metadata "$fw_listen" '' && die "该端口已被 sing-box 节点使用: $fw_listen"
  for fw_check_protocol in $(printf '%s' "$fw_protocols" | jq -r '.[]'); do
    forward_port_conflicts "$fw_listen" "$fw_check_protocol" '' && die "该端口和协议已有转发规则: $fw_listen/$fw_check_protocol"
  done

  install -d -m 0700 "$SB_FORWARD_DIR"
  fw_file=$(forward_config_file "$fw_name")
  jq -n --arg public "$fw_public" --arg external "$fw_external" --arg name "$fw_name" --arg address "$fw_listen_address" --argjson listen "$fw_listen" --arg host "$fw_host" --argjson target "$fw_target" --argjson protocols "$fw_protocols" --arg now "$(timestamp)" \
    '{schema:1,name:$name,enabled:true,listen_address:$address,listen_port:$listen,target:{host:$host,port:$target},protocols:$protocols,resolved_ip:"",created_at:$now,updated_at:$now} | if $public != "" then .public={address:$public,port:($external|tonumber)} else . end' >"$fw_file"
  chmod 0600 "$fw_file"
  if ! command_forward_sync; then rm -f "$fw_file"; return 1; fi
  forward_install_scheduler
  info "端口转发已添加: $fw_name"
  if [ -n "$fw_public" ]; then say "公网入口（未外测）：[$fw_public]:$fw_external"; fi
}

command_forward_change() {
  [ "$#" -ge 1 ] || die '必须指定转发规则名称'
  fw_change_name=$1
  shift
  fw_change_file=$(forward_config_file "$fw_change_name")
  [ -f "$fw_change_file" ] || die "转发规则不存在: $fw_change_name"

  fw_change_address=$(jq -r '.listen_address // "0.0.0.0"' "$fw_change_file")
  fw_change_listen=$(jq -r '.listen_port' "$fw_change_file")
  fw_change_host=$(jq -r '.target.host' "$fw_change_file")
  fw_change_target=$(jq -r '.target.port' "$fw_change_file")
  fw_change_protocol=$(jq -r 'if (.protocols | length) == 2 then "both" else .protocols[0] end' "$fw_change_file")
  fw_change_public=$(jq -r '.public.address // empty' "$fw_change_file")
  fw_change_external=$(jq -r '.public.port // empty' "$fw_change_file")
  fw_change_requested=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --public-address) [ "$#" -ge 2 ] || die '--public-address 需要参数'; fw_change_public=$(forward_normalize_listen "$2"); fw_change_requested=1; shift 2 ;;
      --public-port) [ "$#" -ge 2 ] || die '--public-port 需要参数'; fw_change_external=$2; fw_change_requested=1; shift 2 ;;
      --clear-public) fw_change_public=; fw_change_external=; fw_change_requested=1; shift ;;
      --listen-address) [ "$#" -ge 2 ] || die '--listen-address 需要参数'; fw_change_address=$(forward_normalize_listen "$2"); fw_change_requested=1; shift 2 ;;
      --listen-port|--port) [ "$#" -ge 2 ] || die '--listen-port 需要参数'; fw_change_listen=$2; fw_change_requested=1; shift 2 ;;
      --target-host) [ "$#" -ge 2 ] || die '--target-host 需要参数'; fw_change_host=$2; fw_change_requested=1; shift 2 ;;
      --target-port) [ "$#" -ge 2 ] || die '--target-port 需要参数'; fw_change_target=$2; fw_change_requested=1; shift 2 ;;
      --protocol) [ "$#" -ge 2 ] || die '--protocol 需要参数'; fw_change_protocol=$2; fw_change_requested=1; shift 2 ;;
      *) die "未知的端口转发参数: $1" ;;
    esac
  done
  [ "$fw_change_requested" -eq 1 ] || die '至少指定一项要修改的转发参数'
  validate_port "$fw_change_listen" || die '本机监听端口无效'
  validate_port "$fw_change_target" || die '目标端口无效'
  forward_validate_target "$fw_change_host" || die '目标必须是 IPv4 或具有 A 记录的域名'
  forward_validate_listen "$fw_change_address" || die '监听地址必须是 0.0.0.0 或 IPv6'
  fw_change_protocols=$(forward_protocols_json "$fw_change_protocol") || die '协议必须是 tcp、udp 或 both'
  fw_change_address=$(forward_effective_listen "$fw_change_address" "$fw_change_protocol") || return 1
  if [ -n "$fw_change_public" ]; then fw_change_external=${fw_change_external:-$fw_change_listen}; fi
  forward_validate_mapping "$fw_change_address" "$fw_change_public" "$fw_change_external" || die 'IPv6 公网入口或外部端口无效'
  port_in_metadata "$fw_change_listen" '' && die "该端口已被 sing-box 节点使用: $fw_change_listen"
  for fw_change_check_protocol in $(printf '%s' "$fw_change_protocols" | jq -r '.[]'); do
    forward_port_conflicts "$fw_change_listen" "$fw_change_check_protocol" "$fw_change_name" && die "该端口和协议已有转发规则: $fw_change_listen/$fw_change_check_protocol"
  done

  install -d -m 0700 "$SB_FORWARD_DIR"
  fw_change_candidate=$(mktemp "$SB_FORWARD_DIR/.${fw_change_name}.edit.XXXXXX")
  fw_change_backup=$(mktemp /tmp/sb-forward-change.XXXXXX)
  cp "$fw_change_file" "$fw_change_backup"
  jq --arg public "$fw_change_public" --arg external "$fw_change_external" --arg address "$fw_change_address" --argjson listen "$fw_change_listen" --arg host "$fw_change_host" --argjson target "$fw_change_target" --argjson protocols "$fw_change_protocols" --arg updated "$(timestamp)" '
      (if .target.host == $host then . else .resolved_ip = "" end)
      | (if $public != "" then .public={address:$public,port:($external|tonumber)} else del(.public) end)
      | .listen_address = $address
      | .listen_port = $listen
      | .target.host = $host
      | .target.port = $target
      | .protocols = $protocols
      | .updated_at = $updated
    ' "$fw_change_file" >"$fw_change_candidate"
  chmod 0600 "$fw_change_candidate"

  if ! forward_acquire_sync_lock; then
    rm -f "$fw_change_candidate" "$fw_change_backup"
    die '另一个端口转发同步任务正在运行，请稍后重试'
  fi
  if ! mv "$fw_change_candidate" "$fw_change_file"; then
    rm -f "$fw_change_candidate" "$fw_change_backup"
    forward_release_sync_lock
    warn '无法保存修改后的转发规则'
    return 1
  fi

  if forward_prepare_backend && forward_sync_locked 0 "$fw_prepared_backend"; then
    rm -f "$fw_change_backup"
    forward_release_sync_lock
    info "端口转发已修改: $fw_change_name"
    return 0
  fi

  fw_change_restore=$(mktemp "$SB_FORWARD_DIR/.${fw_change_name}.rollback.XXXXXX")
  cp "$fw_change_backup" "$fw_change_restore"
  chmod 0600 "$fw_change_restore"
  mv "$fw_change_restore" "$fw_change_file"
  if ! forward_prepare_backend || ! forward_sync_locked 1 "$fw_prepared_backend"; then
    warn '旧配置已恢复，但重新同步旧转发规则失败，请立即运行 sb forward sync'
  fi
  rm -f "$fw_change_backup"
  forward_release_sync_lock
  warn "修改失败，已恢复原转发规则: $fw_change_name"
  return 1
}

command_forward_list() {
  printf '%-4s %-20s %-8s %-24s %-22s %-8s\n' 序号 名称 协议 本机端口 目标地址 状态
  fw_index=1
  for fw_name in $(forward_list_names); do
    fw_file=$(forward_config_file "$fw_name")
    fw_protocol=$(jq -r '.protocols|join("+")' "$fw_file")
    fw_listen="$(format_uri_host "$(jq -r '.listen_address // "0.0.0.0"' "$fw_file")"):$(jq -r '.listen_port' "$fw_file")"
    fw_target=$(jq -r '.target.host+":"+(.target.port|tostring)' "$fw_file")
    fw_enabled=$(jq -r 'if .enabled == false then "禁用" else "启用" end' "$fw_file")
    printf '%-4s %-20s %-8s %-24s %-22s %-8s\n' "$fw_index" "$fw_name" "$fw_protocol" "$fw_listen" "$fw_target" "$fw_enabled"
    fw_entry=$(jq -r 'if .public.address then "[\(.public.address)]:\(.public.port)" else empty end' "$fw_file")
    if [ -n "$fw_entry" ]; then printf '     公网入口（未外测）：%s\n' "$fw_entry"; fi
    fw_index=$((fw_index + 1))
  done
}

command_forward_set_enabled() {
  fw_enabled_value=$1; fw_name=$2; fw_file=$(forward_config_file "$fw_name")
  [ -f "$fw_file" ] || die "转发规则不存在: $fw_name"
  fw_enabled_backup=$(mktemp /tmp/sb-forward-enable.XXXXXX) || return 1
  cp -p "$fw_file" "$fw_enabled_backup" || { rm -f "$fw_enabled_backup"; return 1; }
  if ! jq --argjson enabled "$fw_enabled_value" --arg updated "$(timestamp)" '.enabled=$enabled | .updated_at=$updated' "$fw_file" >"$fw_file.tmp" || ! mv "$fw_file.tmp" "$fw_file"; then
    rm -f "$fw_file.tmp" "$fw_enabled_backup"; return 1
  fi
  if command_forward_sync; then rm -f "$fw_enabled_backup"; return 0; fi
  cp -p "$fw_enabled_backup" "$fw_file"
  rm -f "$fw_enabled_backup"
  warn '启用/禁用失败，已恢复原转发配置'
  return 1
}

command_forward_delete() {
  [ "$#" -eq 1 ] || die '必须指定转发规则名称'
  fw_name=$1; fw_file=$(forward_config_file "$fw_name")
  [ -f "$fw_file" ] || die "转发规则不存在: $fw_name"
  fw_backup=$(mktemp /tmp/sb-forward-delete.XXXXXX)
  cp "$fw_file" "$fw_backup"
  rm -f "$fw_file"
  if ! command_forward_sync; then cp "$fw_backup" "$fw_file"; rm -f "$fw_backup"; return 1; fi
  rm -f "$fw_backup"
  if [ -z "$(forward_list_names)" ]; then forward_remove_scheduler; fi
  info "端口转发已删除: $fw_name"
}

command_forward_delete_all() {
  fw_delete_all_yes=0
  case "${1:-}" in
    --yes) fw_delete_all_yes=1; shift ;;
  esac
  [ "$#" -eq 0 ] || die '用法: sb forward delete-all [--yes]'

  fw_delete_all_names=$(forward_list_names)
  [ -n "$fw_delete_all_names" ] || { info '没有可删除的端口转发规则'; return 0; }
  fw_delete_all_count=$(printf '%s\n' "$fw_delete_all_names" | wc -l | tr -d '[:space:]')
  [ "$fw_delete_all_yes" -eq 1 ] || confirm "确定删除全部 $fw_delete_all_count 条端口转发规则吗？" || return 0

  fw_delete_all_backup=$(mktemp -d /tmp/sb-forward-delete-all.XXXXXX)
  install -d -m 0700 "$fw_delete_all_backup/forwards"
  for fw_delete_all_name in $fw_delete_all_names; do
    cp "$(forward_config_file "$fw_delete_all_name")" "$fw_delete_all_backup/forwards/$fw_delete_all_name.json"
    rm -f "$(forward_config_file "$fw_delete_all_name")"
  done

  if command_forward_sync; then
    forward_remove_scheduler
    rm -rf "$fw_delete_all_backup"
    info "已删除全部 $fw_delete_all_count 条端口转发规则"
    return 0
  fi

  rm -f "$SB_FORWARD_DIR"/*.json
  for fw_delete_all_config in "$fw_delete_all_backup/forwards"/*.json; do
    [ -f "$fw_delete_all_config" ] || continue
    cp "$fw_delete_all_config" "$SB_FORWARD_DIR/${fw_delete_all_config##*/}"
  done
  if ! command_forward_sync; then
    warn '旧规则已恢复，但重新同步旧端口转发失败，请立即运行 sb forward sync'
  fi
  rm -rf "$fw_delete_all_backup"
  warn '删除全部端口转发失败，已恢复原转发规则'
  return 1
}

command_forward_status() {
  fw_status_backend=$(forward_select_backend) || { warn '无法检测端口转发后端'; return 1; }
  say "IPv4 转发后端: $fw_status_backend；IPv6 入口: TCP=socat / UDP=sing-box → IPv4"
  if [ "$fw_status_backend" = iptables ]; then
    say 'IPv4 转发状态:'
    sysctl net.ipv4.ip_forward
    say 'DNAT 规则:'
    iptables -t nat -L "$SB_FORWARD_CHAIN_DNAT" -n -v --line-numbers 2>/dev/null || say '尚未创建规则'
  fi
  say '用户态中继服务（TCP socat / IPv6 UDP sing-box）:'
  for fw_status_name in $(forward_list_names); do
    fw_status_file=$(forward_config_file "$fw_status_name")
    for fw_status_protocol in $(jq -r '.protocols[]' "$fw_status_file"); do
      fw_status_unit=$(forward_socat_unit_name "$fw_status_name" "$fw_status_protocol")
      if [ "$fw_status_backend" = iptables ] && ! is_ipv6 "$(jq -r '.listen_address // "0.0.0.0"' "$fw_status_file")"; then continue; fi
      if forward_socat_service_active "$fw_status_unit"; then
        say "$fw_status_name [$fw_status_protocol]: 运行中"
      else
        say "$fw_status_name [$fw_status_protocol]: 未运行"
      fi
    done
  done
}

command_forward() {
  fw_action=${1:-list}; [ "$#" -eq 0 ] || shift
  case "$fw_action" in
    add) command_forward_add "$@" ;;
    change|edit) command_forward_change "$@" ;;
    list|ls) command_forward_list ;;
    sync) command_forward_sync "$@" ;;
    enable) [ "$#" -eq 1 ] || die '必须指定转发规则名称'; command_forward_set_enabled true "$1" ;;
    disable) [ "$#" -eq 1 ] || die '必须指定转发规则名称'; command_forward_set_enabled false "$1" ;;
    delete|del) command_forward_delete "$@" ;;
    delete-all|purge) command_forward_delete_all "$@" ;;
    status) command_forward_status ;;
    install-scheduler) forward_install_scheduler ;;
    *) die '用法: sb forward add|change|list|sync|enable|disable|delete|delete-all|status' ;;
  esac
}

forward_uninstall() {
  forward_remove_scheduler
  forward_socat_clear_all
  forward_clear_rules
}
