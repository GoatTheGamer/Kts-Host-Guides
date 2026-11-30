#!/usr/bin/env bash
# ======================================================================
#   KTS Host  —  Node / Wings Fix
#   Run as root:   sudo bash node-fix.sh
#   Options:       KTS_ANIM=0  disable animation
#                  KTS_ANIM=1  force animation
# ======================================================================
set -o pipefail

# ---------------------------------------------------------------------
#  Palette / animation switches
# ---------------------------------------------------------------------
IS_TTY=0
[[ -t 1 ]] && IS_TTY=1

C_RESET=''; C_DIM=''; C_BOLD=''; C_CY=''; C_MG=''; C_GR=''; C_RD=''; C_YL=''
if [[ $IS_TTY -eq 1 ]]; then
  C_RESET=$'\033[0m'
  C_DIM=$'\033[2;37m'
  C_BOLD=$'\033[1m'
  C_CY=$'\033[38;5;51m'
  C_MG=$'\033[38;5;201m'
  C_GR=$'\033[38;5;46m'
  C_RD=$'\033[38;5;196m'
  C_YL=$'\033[38;5;220m'
fi

ANIM=0
case "${KTS_ANIM:-auto}" in
  1) ANIM=1 ;;
  0) ANIM=0 ;;
  *) [[ $IS_TTY -eq 1 ]] && ANIM=1 ;;
esac

TOTAL_STEPS=2
STEP_NO=0
FAILED=()
START_ALL=$SECONDS
CUR_T0=$SECONDS
PANEL_FQDN=''

# ---------------------------------------------------------------------
#  Banner
# ---------------------------------------------------------------------
banner() {
  local lines=(
    '  ██╗  ██╗████████╗███████╗    ██╗  ██╗ ██████╗ ███████╗████████╗'
    '  ██║ ██╔╝╚══██╔══╝██╔════╝    ██║  ██║██╔═══██╗██╔════╝╚══██╔══╝'
    '  █████╔╝    ██║   ███████╗    ███████║██║   ██║███████╗   ██║   '
    '  ██╔═██╗    ██║   ╚════██║    ██╔══██║██║   ██║╚════██║   ██║   '
    '  ██║  ██╗   ██║   ███████║    ██║  ██║╚██████╔╝███████║   ██║   '
    '  ╚═╝  ╚═╝   ╚═╝   ╚══════╝    ╚═╝  ╚═╝ ╚═════╝ ╚══════╝   ╚═╝   '
  )
  local shading=( $'\033[38;5;51m' $'\033[38;5;45m' $'\033[38;5;39m' $'\033[38;5;33m' $'\033[38;5;27m' $'\033[38;5;21m' )
  local i
  printf '\n'
  for i in "${!lines[@]}"; do
    if [[ $ANIM -eq 1 ]]; then
      printf '%s%s%s\n' "${shading[$i]}" "${lines[$i]}" "$C_RESET"
      sleep 0.045
    else
      printf '%s%s%s\n' "${shading[$i]}" "${lines[$i]}" "$C_RESET"
    fi
  done
  printf '\n  %s%sNODE FIX%s %s·%s %s%s%s\n' \
    "$C_BOLD" "$C_MG" "$C_RESET" "$C_DIM" "$C_RESET" "$C_CY" "wings network repair" "$C_RESET"
  printf '  %s%s%s\n\n' "$C_DIM" "──────────────────────────────────────────────────────────────────" "$C_RESET"
}

# ---------------------------------------------------------------------
#  Per-step animated progress
# ---------------------------------------------------------------------
spinner() {
  local pid=$1 label=$2
  local frames=( '⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏' )
  local w=24 seg=6 i=0 pos=0 k bar
  while kill -0 "$pid" 2>/dev/null; do
    bar=''
    for ((k = 0; k < w; k++)); do
      if (( ((k - pos + w) % w) < seg )); then
        bar+='█'
      else
        bar+='░'
      fi
    done
    printf '\r  %s%s%s %-32.32s %s%s%s %s%2ss%s' \
      "$C_MG" "${frames[$i]}" "$C_RESET" "$label" \
      "$C_CY" "$bar" "$C_RESET" \
      "$C_DIM" "$((SECONDS - CUR_T0))" "$C_RESET"
    i=$(( (i + 1) % 10 ))
    pos=$(( (pos + 1) % w ))
    sleep 0.09
  done
  printf '\r\033[K'
}

progress_bar() {
  local done=$1 total=$2 width=30 filled k out=''
  filled=$(( done * width / total ))
  for ((k = 0; k < width; k++)); do
    if (( k < filled )); then out+='▓'; else out+='░'; fi
  done
  printf '  %s%s%s %s%d/%d%s' "$C_CY" "$out" "$C_RESET" "$C_DIM" "$done" "$total" "$C_RESET"
}

run_step() {
  local title=$1 cmd=$2
  local log rc=0 dur line
  STEP_NO=$((STEP_NO + 1))
  log=$(mktemp)

  printf '\n'
  progress_bar $((STEP_NO - 1)) "$TOTAL_STEPS"
  printf '\n  %s▸ [%d/%d]%s %s%s%s\n' \
    "$C_CY" "$STEP_NO" "$TOTAL_STEPS" "$C_RESET" "$C_BOLD" "$title" "$C_RESET"

  CUR_T0=$SECONDS
  ( eval "$cmd" ) >"$log" 2>&1 &
  local pid=$!

  if [[ $ANIM -eq 1 ]]; then
    spinner "$pid" "$title"
  else
    printf '  %s… %s%s\n' "$C_DIM" "working" "$C_RESET"
  fi

  wait "$pid" || rc=$?
  dur=$((SECONDS - CUR_T0))

  if [[ $rc -eq 0 ]]; then
    printf '  %s✔ done%s %s(%ss)%s\n' "$C_GR" "$C_RESET" "$C_DIM" "$dur" "$C_RESET"
    while IFS= read -r line; do
      printf '      %s%s%s\n' "$C_DIM" "$line" "$C_RESET"
    done < "$log"
  else
    printf '  %s✘ failed%s %s(exit %d, %ss)%s\n' "$C_RD" "$C_RESET" "$C_DIM" "$rc" "$dur" "$C_RESET"
    while IFS= read -r line; do
      printf '      %s%s%s\n' "$C_DIM" "$line" "$C_RESET"
    done < <(tail -n 40 "$log")
    FAILED+=("$title (exit $rc)")
    rm -f "$log"
    return 1
  fi
  rm -f "$log"
}

# ---------------------------------------------------------------------
#  Ask for the panel FQDN
# ---------------------------------------------------------------------
ask_fqdn() {
  local v
  printf '\n  %s%sEnter the panel FQDN%s %s(e.g. panel.example.com)%s\n' \
    "$C_BOLD" "$C_CY" "$C_RESET" "$C_DIM" "$C_RESET"
  while :; do
    printf '  %s❯%s panel FQDN: ' "$C_MG" "$C_RESET"
    if ! IFS= read -r v; then
      printf '\n  %sNo input received, aborting.%s\n\n' "$C_RD" "$C_RESET"
      exit 1
    fi
    v="${v#http://}"; v="${v#https://}"; v="${v%%/*}"
    v="${v,,}"; v="${v// /}"
    [[ -z "$v" ]] && { printf '  %sA FQDN is required.%s\n' "$C_RD" "$C_RESET"; continue; }
    if [[ $v =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$ ]]; then
      PANEL_FQDN=$v
      printf '  %s✔%s remote will be set to %shttps://%s%s\n' \
        "$C_GR" "$C_RESET" "$C_CY" "$PANEL_FQDN" "$C_RESET"
      return 0
    fi
    printf '  %sInvalid FQDN "%s" — use a domain like panel.example.com%s\n' \
      "$C_RD" "$v" "$C_RESET"
  done
}

confirm() {
  local ans
  printf '\n  %sApply the changes above? [y/N]:%s ' "$C_BOLD" "$C_RESET"
  IFS= read -r ans || ans=''
  case "${ans,,}" in
    y|yes) return 0 ;;
    *) printf '\n  %sCancelled — nothing was changed.%s\n\n' "$C_YL" "$C_RESET"; exit 0 ;;
  esac
}

# ---------------------------------------------------------------------
#  Step 1 — Wings network repair (exact command)
# ---------------------------------------------------------------------
kts_network_repair() {
bash -s <<'BASH'
set -Eeuo pipefail

CFG="/etc/pterodactyl/config.yml"
WINGS="/usr/local/bin/wings"
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="${CFG}.backup-${STAMP}"

echo "=========================================="
echo "  MIRACLE NODES | WINGS NETWORK REPAIR"
echo "=========================================="

if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR: Run this command as root."
  exit 1
fi

if [ ! -f "$CFG" ] || [ ! -x "$WINGS" ]; then
  echo "ERROR: Wings or its configuration was not found."
  exit 1
fi

if ! command -v docker >/dev/null 2>&1; then
  echo "ERROR: Docker CLI is unavailable."
  exit 1
fi

echo "[1/5] Checking existing Docker networks..."
docker info >/dev/null

if docker network inspect pterodactyl_nw >/dev/null 2>&1; then
  EXISTING="$(docker network inspect pterodactyl_nw \
    --format '{{range .IPAM.Config}}{{.Subnet}} {{.Gateway}}{{end}}')"
  echo "Existing pterodactyl_nw: $EXISTING"
else
  echo "pterodactyl_nw does not exist yet."
fi

echo "[2/5] Backing up Wings configuration..."
cp -a "$CFG" "$BACKUP"
echo "Backup: $BACKUP"

echo "[3/5] Checking the Wings Docker configuration..."
if grep -qE '^docker:' "$CFG"; then
  if grep -qE '^[[:space:]]+subnet:[[:space:]]*172\.20\.0\.0/16' "$CFG" &&
     grep -qE '^[[:space:]]+gateway:[[:space:]]*172\.20\.0\.1' "$CFG" &&
     grep -qE '^[[:space:]]+name:[[:space:]]*pterodactyl_nw' "$CFG"; then
    echo "The expected network configuration is already present."
  else
    echo "ERROR: A Docker section exists but differs from the known working config."
    echo "No configuration was overwritten. Review: $CFG"
    exit 1
  fi
else
  cat >> "$CFG" <<'EOF'

docker:
  network:
    interface: 172.20.0.1
    name: pterodactyl_nw
    driver: bridge
    network_mode: pterodactyl_nw
    interfaces:
      v4:
        subnet: 172.20.0.0/16
        gateway: 172.20.0.1
EOF
fi

echo "[4/5] Checking the config and restarting Wings..."
if ! timeout 8 "$WINGS" --debug >/tmp/wings-repair-check.log 2>&1; then
  if grep -qiE 'unknown flag|unknown command|flag provided but not defined' /tmp/wings-repair-check.log; then
    echo "Config check inconclusive; this Wings version does not accept the test invocation."
  else
    echo "Wings validation/startup test failed:"
    tail -40 /tmp/wings-repair-check.log
    cp -a "$BACKUP" "$CFG"
    echo "Restored backup because the test failed."
    exit 1
  fi
fi

systemctl restart wings
sleep 3

echo "[5/5] Final status..."
if systemctl is-active --quiet wings; then
  echo "SUCCESS: Wings is running."
  systemctl status wings --no-pager -l || true
  docker network inspect pterodactyl_nw \
    --format 'Network={{.Name}} Subnet={{range .IPAM.Config}}{{.Subnet}}{{end}} Gateway={{range .IPAM.Config}}{{.Gateway}}{{end}}' \
    || true
  journalctl -u wings -n 15 --no-pager || true
else
  echo "ERROR: Wings did not remain active."
  systemctl stop wings || true
  echo "Recent logs:"
  journalctl -u wings -n 50 --no-pager || true
  echo "Config backup retained at: $BACKUP"
  echo "Inspect the logs before restoring or changing configuration."
  exit 1
fi
BASH
}

# ---------------------------------------------------------------------
#  Step 2 — point Wings remote at the panel FQDN (exact chain)
# ---------------------------------------------------------------------
kts_set_remote() {
  cp /etc/pterodactyl/config.yml /etc/pterodactyl/config.yml.backup && \
  sed -i "s|^remote:.*|remote: 'https://${PANEL_FQDN}'|" /etc/pterodactyl/config.yml && \
  systemctl restart wings
}

step_network_repair() { run_step "wings network repair" 'kts_network_repair'; }
step_remote_fix()     { run_step "set remote + restart wings" 'kts_set_remote'; }

# ---------------------------------------------------------------------
#  Summary
# ---------------------------------------------------------------------
summary() {
  local total=$((SECONDS - START_ALL)) f
  printf '\n'
  progress_bar "$STEP_NO" "$TOTAL_STEPS"
  printf '\n'
  printf '  %s%s%s\n\n' "$C_DIM" "──────────────────────────────────────────────────────────────────" "$C_RESET"

  if [[ ${#FAILED[@]} -eq 0 ]]; then
    printf '  %s%s✔ NODE FIX COMPLETED%s\n' "$C_BOLD" "$C_GR" "$C_RESET"
    printf '  %sWings remote: %shttps://%s%s\n' "$C_DIM" "$C_CY" "$PANEL_FQDN" "$C_RESET"
    printf '  %sServed from /etc/pterodactyl/config.yml · total time %ss%s\n\n' \
      "$C_DIM" "$total" "$C_RESET"
    exit 0
  fi

  printf '  %s%s✘ FINISHED WITH %d FAILED STEP(S)%s\n' "$C_BOLD" "$C_RD" "${#FAILED[@]}" "$C_RESET"
  for f in "${FAILED[@]}"; do
    printf '    %s· %s%s\n' "$C_YL" "$f" "$C_RESET"
  done
  printf '\n  %sTotal time %ss%s\n\n' "$C_DIM" "$total" "$C_RESET"
  exit 1
}

# ---------------------------------------------------------------------
#  Main
# ---------------------------------------------------------------------
main() {
  if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
    printf '%sThis script must run as root. Try: sudo bash %s%s\n' "$C_RD" "$0" "$C_RESET" >&2
    exit 1
  fi

  if [[ ! -t 0 || ! -t 1 ]]; then
    printf '%sThis script needs an interactive terminal (it asks for the panel FQDN).%s\n' \
      "$C_RD" "$C_RESET" >&2
    exit 1
  fi

  if [[ ! -f /etc/pterodactyl/config.yml ]]; then
    printf '%s/etc/pterodactyl/config.yml not found — is Wings installed on this node?%s\n' \
      "$C_RD" "$C_RESET" >&2
    exit 1
  fi

  banner
  ask_fqdn
  confirm

  step_network_repair || summary
  step_remote_fix || summary
  summary
}

main "$@"
