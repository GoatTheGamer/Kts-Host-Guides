#!/usr/bin/env bash
# ======================================================================
#   KTS HOST  —  NODE SETUP
#   Run as root:   sudo bash node-fix.sh
#   Options:       KTS_ANIM=0  disable animation
#                  KTS_ANIM=1  force animation
#                  KTS_NEW_CERT=1  regenerate the TLS certificate
# ======================================================================
set -o pipefail

# ---------------------------------------------------------------------
#  Palette / animation switches
# ---------------------------------------------------------------------
IS_TTY=0
[[ -t 1 ]] && IS_TTY=1

C_RESET=''; C_DIM=''; C_BOLD=''; C_CY=''; C_MG=''; C_GR=''; C_RD=''; C_YL=''; C_BL=''
if [[ $IS_TTY -eq 1 ]]; then
  C_RESET=$'\033[0m'
  C_DIM=$'\033[2;37m'
  C_BOLD=$'\033[1m'
  C_CY=$'\033[38;5;51m'
  C_MG=$'\033[38;5;201m'
  C_GR=$'\033[38;5;46m'
  C_RD=$'\033[38;5;196m'
  C_YL=$'\033[38;5;220m'
  C_BL=$'\033[38;5;45m'
fi

ANIM=0
case "${KTS_ANIM:-auto}" in
  1) ANIM=1 ;;
  0) ANIM=0 ;;
  *) [[ $IS_TTY -eq 1 ]] && ANIM=1 ;;
esac

TOTAL_STEPS=6
STEP_NO=0
FAILED=()
START_ALL=$SECONDS
CUR_T0=$SECONDS

# collected answers
PANEL_FQDN=''
NODE_FQDN=''
API_URL=''
API_KEY=''
NODE_ID=''
NODE_NEW_CERT=0
[[ ${KTS_NEW_CERT:-0} == 1 ]] && NODE_NEW_CERT=1

# node settings written to the panel
NODE_NAME='KTS-01'
NODE_DESC='Script Made By KTS Host'
NODE_DAEMON_PORT='443'
NODE_SFTP_PORT='2022'
NODE_UPLOAD_MB='1024'
NODE_MEMORY_MB='131072'   # 128 GB
NODE_DISK_MB='71680'      # 70 GB

CERT_DIR='/etc/certs/wing'
CERT_FILE="$CERT_DIR/fullchain.pem"
KEY_FILE="$CERT_DIR/privkey.pem"
CFG='/etc/pterodactyl/config.yml'
WINGS_LOG='/var/log/pterodactyl/wings.log'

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
    printf '%s%s%s\n' "${shading[$i]}" "${lines[$i]}" "$C_RESET"
    [[ $ANIM -eq 1 ]] && sleep 0.045
  done
  printf '\n  %s%sNODE SETUP%s %s·%s %s%s%s\n' \
    "$C_BOLD" "$C_MG" "$C_RESET" "$C_DIM" "$C_RESET" "$C_CY" "tls · network · wings · panel node" "$C_RESET"
  printf '  %s%s%s\n' "$C_DIM" "──────────────────────────────────────────────────────────────────" "$C_RESET"
  printf '  %sYou answer everything first. Nothing is changed until you confirm.%s\n' "$C_DIM" "$C_RESET"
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
#  Prompts
# ---------------------------------------------------------------------
ask_host() { # ask_host "label" -> validated FQDN on stdout
  local label=$1 v
  while :; do
    printf '  %s❯%s %s: ' "$C_MG" "$C_RESET" "$label" >&2
    if ! IFS= read -r v; then
      printf '\n  %sNo input received, aborting.%s\n\n' "$C_RD" "$C_RESET" >&2
      exit 1
    fi
    v="${v#http://}"; v="${v#https://}"; v="${v%%/*}"
    v="${v,,}"; v="${v// /}"
    [[ -z "$v" ]] && { printf '  %sA FQDN is required.%s\n' "$C_RD" "$C_RESET" >&2; continue; }
    if [[ $v =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$ ]]; then
      printf '%s' "$v"
      return 0
    fi
    printf '  %sInvalid FQDN "%s" — use a domain like panel.example.com%s\n' "$C_RD" "$v" "$C_RESET" >&2
  done
}

ask_secret() { # ask_secret "label" -> value on stdout, not echoed
  local label=$1 v
  printf '  %s❯%s %s %s(hidden)%s ' "$C_MG" "$C_RESET" "$label" "$C_DIM" "$C_RESET" >&2
  if ! IFS= read -r -s v; then
    printf '\n' >&2
    return 1
  fi
  printf '\n' >&2
  printf '%s' "$v"
}

ask_yn() { # ask_yn "question" [y|n]
  local q=$1 def=${2:-n} hint ans
  [[ $def == y ]] && hint='[Y/n]' || hint='[y/N]'
  while :; do
    printf '  %s?%s %s %s%s%s ' "$C_MG" "$C_RESET" "$q" "$C_DIM" "$hint" "$C_RESET"
    IFS= read -r ans || return 1
    ans=${ans:-$def}
    case "${ans,,}" in
      y|yes) return 0 ;;
      n|no)  return 1 ;;
      *)     printf '  %sPlease answer y or n.%s\n' "$C_YL" "$C_RESET" ;;
    esac
  done
}

wizard() {
  printf '\n\n  %s%sCONFIGURATION%s %s·%s %sanswer once, the script does the rest%s\n' \
    "$C_BOLD" "$C_MG" "$C_RESET" "$C_DIM" "$C_RESET" "$C_DIM" "$C_RESET"
  printf '  %s%s%s\n' "$C_DIM" "──────────────────────────────────────────────────────────────────" "$C_RESET"

  printf '\n  %sPanel domain (used for the Wings remote line):%s\n' "$C_BOLD" "$C_RESET"
  PANEL_FQDN=$(ask_host "panel FQDN")
  printf '  %s✔%s remote → %shttps://%s%s\n' "$C_GR" "$C_RESET" "$C_CY" "$PANEL_FQDN" "$C_RESET"

  printf '\n  %sNode domain (this node, used for the certificate + panel node):%s\n' "$C_BOLD" "$C_RESET"
  NODE_FQDN=$(ask_host "node FQDN")
  printf '  %s✔%s node → %s%s%s\n' "$C_GR" "$C_RESET" "$C_CY" "$NODE_FQDN" "$C_RESET"

  printf '\n  %sCreate the panel node automatically?%s %s(needs a panel Application API key)%s\n' \
    "$C_BOLD" "$C_RESET" "$C_DIM" "$C_RESET"
  if ask_yn "Apply the node settings (KTS-01, port 443, 128 GB RAM, 70 GB disk) in the panel?" y; then
    printf '  %sPanel URL%s %s[default: https://%s]%s\n' "$C_DIM" "$C_RESET" "$C_DIM" "$PANEL_FQDN" "$C_RESET"
    printf '  %s❯%s panel URL: ' "$C_MG" "$C_RESET"
    IFS= read -r API_URL
    API_URL=${API_URL:-https://$PANEL_FQDN}
    API_URL="${API_URL#http://}"; API_URL="https://${API_URL#https://}"; API_URL="${API_URL%/}"
    API_KEY=$(ask_secret "Application API key (ptla_…)") || API_KEY=''
    if [[ -z $API_KEY ]]; then
      printf '  %s!%s no key given — the node settings will only be printed%s\n' "$C_YL" "$C_RESET"
    fi
  else
    printf '  %s·%s the node settings will only be printed%s\n' "$C_YL" "$C_RESET"
  fi
}

show_config() {
  local cert_note='create new'
  [[ -f $CERT_FILE && -f $KEY_FILE && $NODE_NEW_CERT -eq 0 ]] && cert_note='keep existing'
  printf '\n  %s%s%s\n' "$C_DIM" "──────────────────────────────────────────────────────────────────" "$C_RESET"
  printf '  %s%sREVIEW%s\n\n' "$C_BOLD" "$C_CY" "$C_RESET"
  kv "Panel FQDN"   "https://$PANEL_FQDN"
  kv "Node FQDN"    "$NODE_FQDN"
  kv "TLS cert"     "$CERT_FILE ($cert_note)"
  kv "Node name"    "$NODE_NAME"
  kv "Daemon port"  "$NODE_DAEMON_PORT"
  kv "Upload size"  "${NODE_UPLOAD_MB} MB"
  kv "RAM / disk"   "128 GB / 70 GB"
  kv "Description"  "$NODE_DESC"
  kv "Panel API"    "${API_KEY:+$API_URL (key set)}${API_KEY:-not used — settings printed only}"
  printf '\n  %s%s%s\n' "$C_DIM" "──────────────────────────────────────────────────────────────────" "$C_RESET"
}

kv() { # kv "Label" "Value"
  printf '      %s%-14s%s %s%s%s\n' "$C_DIM" "$1" "$C_RESET" "$C_BL" "$2" "$C_RESET"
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
#  Step 1 — self-signed TLS certificate
# ---------------------------------------------------------------------
kts_certs() {
  make_cert() {
    mkdir -p "$CERT_DIR"
    chmod 700 "$CERT_DIR"
    openssl req -x509 -nodes -newkey rsa:2048 -days 3650 -sha256 \
      -keyout "$KEY_FILE" -out "$CERT_FILE" \
      -subj "/C=IN/O=KTS Host/CN=${NODE_FQDN}" \
      -addext "subjectAltName=DNS:${NODE_FQDN}" >/dev/null 2>&1
    chmod 600 "$KEY_FILE"
    chmod 644 "$CERT_FILE"
  }

  if ! command -v openssl >/dev/null 2>&1; then
    echo "openssl is not installed."
    if command -v apt-get >/dev/null 2>&1; then
      DEBIAN_FRONTEND=noninteractive apt-get update -qq && \
      DEBIAN_FRONTEND=noninteractive apt-get install -y -qq openssl
    fi
    command -v openssl >/dev/null 2>&1 || { echo "ERROR: openssl missing, cannot create certificates."; return 1; }
  fi

  if [[ -f $CERT_FILE && -f $KEY_FILE && $NODE_NEW_CERT -eq 0 ]]; then
    echo "Existing certificate kept: $CERT_FILE"
    openssl x509 -in "$CERT_FILE" -noout -subject -enddate 2>/dev/null || true
  else
    [[ -f $CERT_FILE ]] && cp -a "$CERT_FILE" "${CERT_FILE}.bak-$(date +%Y%m%d-%H%M%S)"
    [[ -f $KEY_FILE ]] && cp -a "$KEY_FILE" "${KEY_FILE}.bak-$(date +%Y%m%d-%H%M%S)"
    make_cert || { echo "ERROR: certificate generation failed."; return 1; }
    echo "Created self-signed certificate for $NODE_FQDN"
    openssl x509 -in "$CERT_FILE" -noout -subject -dates || true
  fi

  openssl x509 -in "$CERT_FILE" -noout -text 2>/dev/null | grep -A1 "Subject Alternative Name" || true
  echo "cert: $CERT_FILE"
  echo "key : $KEY_FILE"
}

# ---------------------------------------------------------------------
#  Step 2 — Wings network repair (exact command)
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
#  Step 3 — enable TLS in config.yml (self-signed certs, port kept)
# ---------------------------------------------------------------------
kts_tls_config() {
  local backup="${CFG}.backup-tls-$(date +%Y%m%d-%H%M%S)"
  cp -a "$CFG" "$backup" || { echo "ERROR: cannot back up $CFG"; return 1; }
  echo "Backup: $backup"

  python3 - "$CFG" "$CERT_FILE" "$KEY_FILE" <<'PY'
import re, sys

path, cert, key = sys.argv[1], sys.argv[2], sys.argv[3]
lines = open(path, encoding="utf-8").read().splitlines()

def ind(s):
    return len(s) - len(s.lstrip(" "))

start = next((i for i, l in enumerate(lines) if re.match(r"^api:\s*$", l)), None)
if start is None:
    print("ERROR: no api: section in config.yml")
    sys.exit(1)

end = len(lines)
for j in range(start + 1, len(lines)):
    if lines[j].strip() and ind(lines[j]) == 0:
        end = j
        break

block = lines[start:end]
wanted = {"enabled": "true", "cert": cert, "key": key}

ssl_i = next((i for i, l in enumerate(block) if re.match(r"^\s+ssl:\s*$", l)), None)
if ssl_i is None:
    new = block + ["  ssl:", "    enabled: true", "    cert: %s" % cert, "    key: %s" % key]
else:
    sub_end = len(block)
    for j in range(ssl_i + 1, len(block)):
        if block[j].strip() and ind(block[j]) <= 2:
            sub_end = j
            break
    sub = block[ssl_i:sub_end]
    out = [sub[0]]
    seen = set()
    for l in sub[1:]:
        m = re.match(r"^\s+([A-Za-z_]+):", l)
        if m and m.group(1) in wanted:
            k = m.group(1)
            out.append("    %s: %s" % (k, wanted[k]))
            seen.add(k)
        else:
            out.append(l)
    for k in ("enabled", "cert", "key"):
        if k not in seen:
            out.append("    %s: %s" % (k, wanted[k]))
    new = block[:ssl_i] + out + block[sub_end:]

lines[start:end] = new
open(path, "w", encoding="utf-8").write("\n".join(lines) + "\n")
print("api.ssl enabled with the KTS certificate")
PY

  echo "--- api section ---"
  sed -n '/^api:/,/^[a-z]/p' "$CFG" | sed '$d' || true
}

# ---------------------------------------------------------------------
#  Step 4 — point Wings remote at the panel FQDN (exact chain)
# ---------------------------------------------------------------------
kts_set_remote() {
  cp /etc/pterodactyl/config.yml /etc/pterodactyl/config.yml.backup && \
  sed -i "s|^remote:.*|remote: 'https://${PANEL_FQDN}'|" /etc/pterodactyl/config.yml && \
  systemctl restart wings
}

# ---------------------------------------------------------------------
#  Step 5 — Wings HTTPS recovery check (exact command)
# ---------------------------------------------------------------------
kts_recovery_check() {
bash <<'BASH'
set -u
CFG=/etc/pterodactyl/config.yml


echo "[1/6] Checking TLS files..."
if ! test -r /etc/certs/wing/fullchain.pem ||
   ! test -r /etc/certs/wing/privkey.pem; then
  echo "ERROR: TLS certificate/key missing or unreadable."
  echo "Restore the correct files before restarting Wings."
  exit 1
fi

echo "[2/6] Checking port 8080..."
ss -ltnp 'sport = :8080' || true

echo "[3/6] Restarting Wings..."
if ! systemctl restart wings; then
  echo "ERROR: Wings restart failed."
  journalctl -u wings -n 40 --no-pager
  exit 1
fi

sleep 3

echo "[4/6] Checking service and ports..."
systemctl is-active wings || true
ss -ltnp | grep -E ':(8080|2022)\b' || true

echo "[5/6] Testing local HTTPS..."
curl -skS --connect-timeout 3 --max-time 5 \
  -o /dev/null -w 'Local HTTPS status: %{http_code}\n' \
  https://127.0.0.1:8080/ || true

echo "[6/6] Latest errors and logs..."
grep -iE 'FATAL|ERROR|overlap|invalid pool|total_configs' \
  /var/log/pterodactyl/wings.log | tail -25 || true
journalctl -u wings -n 20 --no-pager

echo
echo "Recovery check finished."
echo "If public HTTPS still fails, check Panel node FQDN, SSL, daemon port, and proxy/tunnel routing."
BASH
}

# ---------------------------------------------------------------------
#  Step 6 — panel node settings
# ---------------------------------------------------------------------
kts_node_settings() {
  echo "PANEL NODE SETTINGS"
  echo "  name        : $NODE_NAME"
  echo "  fqdn        : $NODE_FQDN"
  echo "  daemon port : $NODE_DAEMON_PORT"
  echo "  upload size : $NODE_UPLOAD_MB MB"
  echo "  memory      : $NODE_MEMORY_MB MB (128 GB)"
  echo "  disk        : $NODE_DISK_MB MB (70 GB)"
  echo "  description : $NODE_DESC"
  echo

  if [[ -z $API_KEY ]]; then
    echo "No Application API key given — enter the values above in the panel:"
    echo "  Admin → Nodes → your node → Settings."
    return 0
  fi

  if ! command -v curl >/dev/null 2>&1 || ! command -v python3 >/dev/null 2>&1; then
    echo "curl/python3 missing — enter the values above in the panel instead."
    return 0
  fi

  local list py id
  if ! list=$(curl -fsS --max-time 20 \
        -H "Authorization: Bearer $API_KEY" \
        -H 'Accept: application/json' \
        "$API_URL/api/application/nodes?per_page=100" 2>/dev/null); then
    echo "Could not reach the panel API at $API_URL."
    echo "Enter the values above manually: Admin → Nodes → your node → Settings."
    return 0
  fi

  py=$(mktemp)
  cat >"$py" <<'PY'
import json, sys
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(0)
fqdn = sys.argv[1]
for node in data.get("data", []):
    a = node.get("attributes", {})
    if a.get("fqdn") == fqdn:
        print(a.get("id"))
        break
PY
  id=$(printf '%s' "$list" | python3 "$py" "$NODE_FQDN")
  rm -f "$py"

  if [[ -z $id ]]; then
    echo "No node with FQDN $NODE_FQDN found in the panel."
    echo "Create the node in the panel first, then re-run this script."
    return 0
  fi
  NODE_ID=$id
  echo "Found panel node id $NODE_ID"

  local body
  body=$(cat <<JSON
{"name":"$NODE_NAME","fqdn":"$NODE_FQDN","description":"$NODE_DESC","memory":$NODE_MEMORY_MB,"disk":$NODE_DISK_MB,"daemon_sftp":$NODE_SFTP_PORT,"daemon_listen":$NODE_DAEMON_PORT,"upload_size":$NODE_UPLOAD_MB,"maintenance_mode":false}
JSON
)

  local out
  if out=$(curl -fsS --max-time 20 -X PATCH \
        -H "Authorization: Bearer $API_KEY" \
        -H 'Accept: application/json' \
        -H 'Content-Type: application/json' \
        -d "$body" \
        "$API_URL/api/application/nodes/$NODE_ID" 2>&1); then
    echo "Node updated in the panel:"
    printf '%s' "$out" | python3 -c 'import json,sys
try:
    a = json.load(sys.stdin)["attributes"]
except Exception:
    sys.exit(0)
print("  name=%s fqdn=%s port=%s upload=%s memory=%s disk=%s" % (
    a.get("name"), a.get("fqdn"), a.get("daemon_listen"),
    a.get("upload_size"), a.get("memory"), a.get("disk")))
print("  description=%s" % a.get("description"))'
  else
    echo "Panel API rejected the update:"
    printf '%s\n' "$out" | tail -5
    echo "Enter the values above manually: Admin → Nodes → your node → Settings."
  fi
}

# ---------------------------------------------------------------------
#  Automatic logs (shown after everything)
# ---------------------------------------------------------------------
show_logs() {
  printf '\n  %s%sWINGS LOGS%s\n' "$C_BOLD" "$C_CY" "$C_RESET"
  printf '  %s%s%s\n' "$C_DIM" "──────────────────────────────────────────────────────────────────" "$C_RESET"
  if [[ $ANIM -eq 1 ]]; then
    local f=( '⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏' ) i
    for i in 0 1 2 3 4 5; do
      printf '\r  %s%s%s %scollecting node logs…%s' "$C_MG" "${f[$i]}" "$C_RESET" "$C_DIM" "$C_RESET"
      sleep 0.08
    done
    printf '\r\033[K'
  fi

  printf '  %sservice%s\n' "$C_DIM" "$C_RESET"
  systemctl is-active wings 2>/dev/null | sed 's/^/      /' || printf '      unknown\n'
  printf '  %slistening ports%s\n' "$C_DIM" "$C_RESET"
  ss -ltnp 2>/dev/null | grep -E ':(8080|2022)\b' | sed 's/^/      /' || printf '      none\n'
  printf '  %swings.log (last 15)%s\n' "$C_DIM" "$C_RESET"
  if [[ -f $WINGS_LOG ]]; then
    tail -n 15 "$WINGS_LOG" 2>/dev/null | sed 's/^/      /'
  else
    printf '      %s not found\n' "$WINGS_LOG"
  fi
  printf '  %sjournalctl (last 15)%s\n' "$C_DIM" "$C_RESET"
  journalctl -u wings -n 15 --no-pager 2>/dev/null | sed 's/^/      /' || printf '      unavailable\n'
  printf '  %s%s%s\n\n' "$C_DIM" "──────────────────────────────────────────────────────────────────" "$C_RESET"
}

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
    printf '  %s%s✔ NODE SETUP COMPLETED%s\n' "$C_BOLD" "$C_GR" "$C_RESET"
    printf '  %sremote   %shttps://%s%s\n' "$C_DIM" "$C_CY" "$PANEL_FQDN" "$C_RESET"
    printf '  %snode     %s%s%s %s(%s GB RAM · 70 GB disk · port %s)%s\n' \
      "$C_DIM" "$C_CY" "$NODE_FQDN" "$C_RESET" "$C_DIM" "128" "$NODE_DAEMON_PORT" "$C_RESET"
    printf '  %scert     %s%s%s\n' "$C_DIM" "$C_CY" "$CERT_FILE" "$C_RESET"
    printf '  %s/config   %s%s%s · total %ss%s\n\n' "$C_DIM" "$C_CY" "$CFG" "$C_RESET" "$C_DIM" "$total" "$C_RESET"
    printf '  %sKTS Host — Powering Your Hosting Journey%s\n\n' "$C_DIM" "$C_RESET"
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
    printf '%sThis script needs an interactive terminal (it asks for the FQDNs).%s\n' \
      "$C_RD" "$C_RESET" >&2
    exit 1
  fi

  if [[ ! -f $CFG ]]; then
    printf '%s%s not found — is Wings installed on this node?%s\n' "$C_RD" "$CFG" "$C_RESET" >&2
    exit 1
  fi

  banner
  wizard
  show_config
  confirm

  run_step "self-signed TLS certificate" 'kts_certs'          || summary
  run_step "wings network repair"        'kts_network_repair' || summary
  run_step "enable TLS in config.yml"    'kts_tls_config'     || summary
  run_step "set remote + restart wings"  'kts_set_remote'     || summary
  run_step "wings HTTPS recovery check"  'kts_recovery_check' || summary
  run_step "panel node settings"         'kts_node_settings'  || true

  show_logs
  summary
}

main "$@"
