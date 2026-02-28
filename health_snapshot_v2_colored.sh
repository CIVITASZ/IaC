#!/bin/bash
# health_snapshot_v2_colored.sh
# Proxmox / Linux Boot & Health Baseline Snapshot (Enterprise-style: Sky Blue + Green)

set -euo pipefail

# ---------- Color & Style ----------
if [ -t 1 ]; then
  # 24-bit colors (enterprise sky blue / green)
  SKY="\033[38;2;74;144;226m"   # sky blue
  GRN="\033[38;2;46;204;113m"   # green
  YLW="\033[38;2;241;196;15m"   # yellow
  RED="\033[38;2;231;76;60m"    # red
  DIM="\033[2m"
  BLD="\033[1m"
  RST="\033[0m"
else
  SKY=""; GRN=""; YLW=""; RED=""; DIM=""; BLD=""; RST=""
fi

hr() { echo -e "${DIM}==================================================================${RST}"; }
sec() { echo -e "\n${SKY}${BLD}▶ $1${RST}"; }
sub() { echo -e "${DIM}— $1${RST}"; }
ok()  { echo -e "${GRN}${BLD}OK${RST}  $*"; }
warn(){ echo -e "${YLW}${BLD}WARN${RST} $*"; }
bad() { echo -e "${RED}${BLD}FAIL${RST} $*"; }

have_cmd() { command -v "$1" >/dev/null 2>&1; }

# ---------- Header / Key Facts ----------
HOST="$(hostname)"
DATE="$(date --iso-8601=seconds 2>/dev/null || date)"
BOOT_ID="$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo unknown)"
KERNEL="$(uname -r)"
UPTIME="$(uptime | sed 's/^[ \t]*//')"

# systemd-analyze parse (if available)
TOTAL_SEC=""
USERSPACE_SEC=""
SYSTEMD_ANALYZE_OUT=""
if have_cmd systemd-analyze; then
  SYSTEMD_ANALYZE_OUT="$(systemd-analyze 2>/dev/null || true)"
  USERSPACE_SEC="$(echo "$SYSTEMD_ANALYZE_OUT" | awk -F'[=+]' '
    /Startup finished in/{
      for(i=1;i<=NF;i++){
        if($i ~ /\(userspace\)/){ gsub(/[^0-9.]/,"",$i); print $i; exit }
      }
    }')"
  TOTAL_SEC="$(echo "$SYSTEMD_ANALYZE_OUT" | awk -F'=' '/Startup finished in/{gsub(/[^0-9.]/,"",$2); print $2; exit}')"
fi

# Failed units summary
FAILED_UNITS=""
FAILED_COUNT="0"
if have_cmd systemctl; then
  FAILED_UNITS="$(systemctl --failed --no-pager 2>/dev/null || true)"
  if [ -n "$FAILED_UNITS" ] && ! echo "$FAILED_UNITS" | grep -qE '0 loaded units listed|0 units listed'; then
    FAILED_COUNT="$(echo "$FAILED_UNITS" | awk 'BEGIN{c=0} /^[[:space:]]*●/ {c++} END{print c}')"
    # fallback if bullet not present
    if [ "$FAILED_COUNT" = "0" ]; then
      FAILED_COUNT="$(echo "$FAILED_UNITS" | awk 'BEGIN{c=0} NR>1 && $1 ~ /^[a-zA-Z0-9_.@-]+\.service$/ {c++} END{print c}')"
    fi
  fi
fi

# ZFS health summary
ZFS_SUMMARY="N/A"
ZFS_UNHEALTHY=0
ZPOOL_X=""
if have_cmd zpool; then
  ZPOOL_X="$(zpool status -x 2>/dev/null || true)"
  if echo "$ZPOOL_X" | grep -qi "all pools are healthy"; then
    ZFS_SUMMARY="healthy"
  elif echo "$ZPOOL_X" | grep -qi "no pools available"; then
    ZFS_SUMMARY="no pools"
  else
    ZFS_SUMMARY="unhealthy"
    ZFS_UNHEALTHY=1
  fi
fi

# pvesm status summary (if present)
PVESM_STATUS=""
if have_cmd pvesm; then
  PVESM_STATUS="$(pvesm status 2>/dev/null || true)"
fi

# dmesg errors summary
DMESG_ERR=""
if have_cmd dmesg; then
  if dmesg -l err,crit,alert,emerg >/dev/null 2>&1; then
    DMESG_ERR="$(dmesg -T -l err,crit,alert,emerg 2>/dev/null || true)"
  else
    DMESG_ERR="$(dmesg -T 2>/dev/null | grep -iE "error|fail|critical|panic" || true)"
  fi
fi
DMESG_ERR_LINES="$(echo "$DMESG_ERR" | sed '/^\s*$/d' | wc -l | awk '{print $1}')"

# journal errors (boot priority<=3)
JOURNAL_P3=""
if have_cmd journalctl; then
  JOURNAL_P3="$(journalctl -b -p 3 --no-pager 2>/dev/null || true)"
fi
JOURNAL_P3_LINES="$(echo "$JOURNAL_P3" | sed '/^\s*$/d' | wc -l | awk '{print $1}')"

# SMART summary quick
SMART_SUMMARY=""
if have_cmd smartctl; then
  for d in /dev/sd? /dev/nvme?n1; do
    [ -e "$d" ] || continue
    line="$(smartctl -H "$d" 2>/dev/null | grep -E "SMART overall-health|SMART Health Status|result" | head -n 1 || true)"
    [ -n "$line" ] || line="(no health line)"
    SMART_SUMMARY+="$d: $line"$'\n'
  done
fi
SMART_SUMMARY_LINES="$(echo "$SMART_SUMMARY" | sed '/^\s*$/d' | wc -l | awk '{print $1}')"

# ---------- Print Banner ----------
hr
echo -e "${SKY}${BLD}PVE Health Snapshot${RST}  ${DIM}(sky blue headers, green OK)${RST}"
hr
echo -e "${BLD}${SKY}HOST${RST}: ${GRN}${HOST}${RST}"
echo -e "${BLD}${SKY}DATE${RST}: ${GRN}${DATE}${RST}"
echo -e "${BLD}${SKY}BOOT_ID${RST}: ${GRN}${BOOT_ID}${RST}"
echo -e "${BLD}${SKY}KERNEL${RST}: ${GRN}${KERNEL}${RST}"
echo -e "${BLD}${SKY}UPTIME${RST}: ${GRN}${UPTIME}${RST}"
hr

# ---------- Key Summary (Formatted) ----------
sec "Key Summary"
# Boot time
if [ -n "$TOTAL_SEC" ] && [ -n "$USERSPACE_SEC" ]; then
  echo -e "${SKY}${BLD}boot_time${RST}: total=${GRN}${TOTAL_SEC}s${RST} userspace=${GRN}${USERSPACE_SEC}s${RST}"
else
  warn "systemd-analyze unavailable; boot_time not parsed"
fi

# ZFS health
if have_cmd zpool; then
  if [ "$ZFS_UNHEALTHY" -eq 0 ] && [ "$ZFS_SUMMARY" = "healthy" ]; then
    ok "ZFS: $ZFS_SUMMARY"
  elif [ "$ZFS_SUMMARY" = "no pools" ]; then
    warn "ZFS: $ZFS_SUMMARY (non-ZFS host or pools not imported)"
  else
    bad "ZFS: $ZFS_SUMMARY"
  fi
else
  warn "ZFS: zpool not installed"
fi

# failed units
if [ "$FAILED_COUNT" != "0" ]; then
  bad "systemd failed units: ${FAILED_COUNT}"
else
  ok "systemd failed units: 0"
fi

# kernel / journal error counts
if [ "${DMESG_ERR_LINES}" -gt 0 ]; then
  warn "kernel dmesg errors: ${DMESG_ERR_LINES} lines (showing below)"
else
  ok "kernel dmesg errors: 0"
fi

if [ "${JOURNAL_P3_LINES}" -gt 0 ]; then
  warn "journal priority<=3 (this boot): ${JOURNAL_P3_LINES} lines (showing below)"
else
  ok "journal priority<=3 (this boot): 0"
fi

# SMART summary presence
if have_cmd smartctl; then
  if [ "${SMART_SUMMARY_LINES}" -gt 0 ]; then
    ok "SMART quick check: ${SMART_SUMMARY_LINES} device(s)"
  else
    warn "SMART quick check: no /dev/sd? or /dev/nvme?n1 matched"
  fi
else
  warn "SMART quick check: smartctl not installed"
fi

# ---------- Detailed Sections ----------
sec "SYSTEMD ANALYZE"
if [ -n "$SYSTEMD_ANALYZE_OUT" ]; then
  echo "$SYSTEMD_ANALYZE_OUT"
else
  echo "systemd-analyze not available"
fi

sub "Top startup units (blame, top 30)"
if have_cmd systemd-analyze; then
  systemd-analyze blame 2>/dev/null | head -30 || true
else
  echo "systemd-analyze not available"
fi

sec "FAILED UNITS"
if [ -n "$FAILED_UNITS" ] && ! echo "$FAILED_UNITS" | grep -qE '0 loaded units listed|0 units listed'; then
  echo "$FAILED_UNITS"
else
  ok "No failed units"
fi

sec "JOURNAL (boot, priority<=3)"
if [ "${JOURNAL_P3_LINES}" -gt 0 ]; then
  echo "$JOURNAL_P3"
else
  ok "No priority<=3 messages for this boot"
fi

sec "DMESG (err/crit/alert/emerg)"
if [ "${DMESG_ERR_LINES}" -gt 0 ]; then
  echo "$DMESG_ERR"
else
  ok "No kernel errors at err+ level"
fi

sec "ZFS STATUS"
if have_cmd zpool; then
  echo "$ZPOOL_X"
  sub "zpool list (name/health/size/alloc/free/frag/cap)"
  zpool list -o name,health,size,alloc,free,frag,cap 2>/dev/null || true
else
  echo "ZFS not installed"
fi

sec "PROXMOX STORAGE (pvesm status)"
if [ -n "$PVESM_STATUS" ]; then
  echo "$PVESM_STATUS"
else
  echo "pvesm not available"
fi

sec "SMART QUICK CHECK"
if have_cmd smartctl; then
  if [ "${SMART_SUMMARY_LINES}" -gt 0 ]; then
    echo "$SMART_SUMMARY"
  else
    echo "No matching block devices found for /dev/sd? or /dev/nvme?n1"
  fi
else
  echo "smartctl not installed"
fi

sec "PVE PERF"
if have_cmd pveperf; then
  pveperf 2>/dev/null || true
else
  echo "pveperf not available"
fi

sec "MEMORY & LOAD"
free -h 2>/dev/null || true
echo
cat /proc/loadavg 2>/dev/null || true

sec "DISK USAGE"
df -hT 2>/dev/null | grep -vE 'tmpfs|devtmpfs' || true

sec "NETWORK LINKS"
ip -br addr 2>/dev/null || true

hr
echo -e "${DIM}END OF SNAPSHOT${RST}"
