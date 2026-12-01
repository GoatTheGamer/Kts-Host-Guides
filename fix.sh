#!/usr/bin/env bash
# ======================================================================
#   KTS Host  —  Premium VPS Bootstrap
#   Run as root:   sudo bash kts-host-setup.sh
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

TOTAL_STEPS=8
STEP_NO=0
FAILED=()
START_ALL=$SECONDS
CUR_T0=$SECONDS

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
  printf '\n  %s%sPREMIUM VPS BOOTSTRAP%s %s·%s %s%s%s\n' \
    "$C_BOLD" "$C_MG" "$C_RESET" "$C_DIM" "$C_RESET" "$C_CY" "system provisioning" "$C_RESET"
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
  local title=$1 cmd=$2 tolerant=${3:-0}
  local log rc=0 dur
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
  elif [[ $tolerant -eq 1 ]]; then
    printf '  %s✔ done%s %s(%ss · skipped, carrying on)%s\n' "$C_GR" "$C_RESET" "$C_DIM" "$dur" "$C_RESET"
  else
    printf '  %s✘ failed%s %s(exit %d, %ss)%s\n' "$C_RD" "$C_RESET" "$C_DIM" "$rc" "$dur" "$C_RESET"
    local line
    while IFS= read -r line; do
      printf '      %s%s%s\n' "$C_DIM" "$line" "$C_RESET"
    done < <(sed -n '1,12p' "$log")
    FAILED+=("$title (exit $rc)")
  fi
  rm -f "$log"
}

# ---------------------------------------------------------------------
#  Steps (exact commands)
# ---------------------------------------------------------------------
step_sysusers()  { run_step "systemd-sysusers polkit.conf" \
  'systemd-sysusers /usr/lib/sysusers.d/polkit.conf' 1; }

step_getent()    { run_step "verify polkitd group" \
  'getent group polkitd' 1; }

step_repair()    { run_step "repair packages + neofetch" \
  'SYSTEMD_OFFLINE=1 dpkg --configure -a &&
SYSTEMD_OFFLINE=1 apt --fix-broken install -y &&
SYSTEMD_OFFLINE=1 apt install neofetch -y' 1; }

step_docker()    { run_step "install Docker (vfs storage)" \
  'apt update && apt install -y docker.io && mkdir -p /etc/docker && printf '\''{\n  "storage-driver": "vfs"\n}\n'\'' > /etc/docker/daemon.json && systemctl enable docker && systemctl restart docker'; }

step_fastfetch() { run_step "install fastfetch" 'bash <(curl -fsSL https://raw.githubusercontent.com/hopingboyz/linux/main/fastfetch.sh)'; }
step_curl()      { run_step "install curl"      'apt install curl -y'; }
step_sudo()      { run_step "install sudo"      'apt install sudo -y'; }
step_nano()      { run_step "install nano"      'apt install nano -y'; }

# ---------------------------------------------------------------------
#  Summary
# ---------------------------------------------------------------------
summary() {
  local total=$((SECONDS - START_ALL)) f
  printf '\n'
  progress_bar "$TOTAL_STEPS" "$TOTAL_STEPS"
  printf '\n'
  printf '  %s%s%s\n\n' "$C_DIM" "──────────────────────────────────────────────────────────────────" "$C_RESET"

  if [[ ${#FAILED[@]} -eq 0 ]]; then
    printf '  %s%s✔ ALL STEPS COMPLETED%s\n' "$C_BOLD" "$C_GR" "$C_RESET"
    printf '  %sKTS Host is ready · total time %ss%s\n\n' "$C_DIM" "$total" "$C_RESET"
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

  banner
  step_sysusers
  step_getent
  step_repair
  step_docker
  step_fastfetch
  step_curl
  step_sudo
  step_nano
  summary
}

main "$@"
