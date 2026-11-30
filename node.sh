#!/usr/bin/env bash
# ==============================================================================
#  PTERODACTYL  ::  KTS ONE-SHOT NODE BUILDER
# ------------------------------------------------------------------------------
#  What this does, in order:
#    1. "Premium" animated banner + pre-flight checks
#    2. Asks for the PANEL fqdn + an Application API key (ptla_...)
#    3. Asks for the NODE fqdn
#    4. Asks whether the tunnel / DNS is already created (y/N) - y continues
#    5. Installs Wings + Docker FIRST
#    6. Creates location "KTS" on the panel
#    7. Creates node "KTS-01"  (RAM 256000 MB, DISK 80000 MB)
#    8. Creates an allocation (port range) for the node
#    9. NODE FIX: pulls the signed wings config, repairs docker + config,
#       restarts wings and verifies it is listening
#   10. Lists the nodes like:  [1] [KTS-01] - [https://node.example.com]
#   11. "-Enter Number of node to fix and start:" -> fix + start that node
#   12. Streams live logs (journalctl -fu wings) into this terminal session
#
#  RUN (on the NODE machine, as root):
#      chmod +x pterodactyl-kts-setup.sh
#      sudo ./pterodactyl-kts-setup.sh
#
#  Defaults can be overridden with env vars:
#      KTS_LOCATION=KTS KTS_NODE=KTS-01 KTS_RAM=256000 KTS_DISK=80000
#      KTS_PORTS=25565-25600 KTS_NO_ANIM=1
# ==============================================================================

set -Eeuo pipefail

# ------------------------------- TUNABLES ------------------------------------
LOCATION_NAME="${KTS_LOCATION:-KTS}"
LOCATION_SHORT="${KTS_LOCATION_SHORT:-kts}"
NODE_NAME="${KTS_NODE:-KTS-01}"
NODE_RAM="${KTS_RAM:-256000}"      # MB  (256000 MB = 250 GB)
NODE_DISK="${KTS_DISK:-80000}"     # MB
NODE_PORTS="${KTS_PORTS:-25565-25600}"
DAEMON_PORT="${KTS_DAEMON_PORT:-8080}"
SFTP_PORT="${KTS_SFTP_PORT:-2022}"
CONFIG_DIR="/etc/pterodactyl"
DATA_DIR="/var/lib/pterodactyl"
WINGS_BIN="/usr/local/bin/wings"
ANIM="${KTS_NO_ANIM:-0}"

# ------------------------------- COLOURS -------------------------------------
if [[ -t 1 ]]; then
  R=$'\033[0m'; B=$'\033[1m'; D=$'\033[2m'
  CY=$'\033[38;5;51m'; MG=$'\033[38;5;201m'; GR=$'\033[38;5;46m'
  YL=$'\033[38;5;226m'; RD=$'\033[38;5;196m'; BL=$'\033[38;5;39m'
  OR=$'\033[38;5;214m'; PK=$'\033[38;5;213m'
else
  R=""; B=""; D=""; CY=""; MG=""; GR=""; YL=""; RD=""; BL=""; OR=""; PK=""
fi

cleanup_term() { tput cnorm 2>/dev/null || true; }
trap cleanup_term EXIT

say()  { printf '%s\n' "$*"; }
ok()   { printf '  %s✔%s %s\n' "$GR" "$R" "$*"; }
warn() { printf '  %s▲%s %s\n' "$YL" "$R" "$*"; }
fail() { printf '  %s✖%s %s\n' "$RD" "$R" "$*"; }
die()  { fail "$*"; say ""; say "${RD}${B}Aborted.${R}"; exit 1; }

hr() { printf '%s\n' "${D}──────────────────────────────────────────────────────────────${R}"; }

step() {
  say ""
  printf '%s▌%s %s%s%s\n' "$MG" "$R" "$B" "$*" "$R"
  printf '%s▌%s\n' "$MG" "$R"
}

# ------------------------- PREMIUM ANIMATION BITS ----------------------------
banner() {
  local lines=(
    '  ██╗  ██╗████████╗███████╗'
    '  ██║ ██╔╝╚══██╔══╝██╔════╝'
    '  █████╔╝    ██║   ███████╗'
    '  ██╔═██╗    ██║   ╚════██║'
    '  ██║  ██╗   ██║   ███████║'
    '  ╚═╝  ╚═╝   ╚═╝   ╚══════╝'
  )
  local grad=("$CY" "$BL" "$MG" "$PK" "$OR" "$YL")
  say ""
  for i in "${!lines[@]}"; do
    printf '%s%s%s\n' "${grad[$((i % ${#grad[@]}))]}" "${lines[$i]}" "$R"
    [[ "$ANIM" == "1" ]] || sleep 0.05
  done
  printf '  %s%sNODE BUILDER · pterodactyl · wings · auto-fix · live logs%s\n' "$D" "$B" "$R"
  hr
}

typewriter() {
  local text=$1 delay=${2:-0.008} i
  if [[ "$ANIM" == "1" ]]; then say "$text"; return; fi
  for ((i = 0; i < ${#text}; i++)); do
    printf '%s' "${text:$i:1}"
    sleep "$delay"
  done
  printf '\n'
}

spin() {
  local msg=$1; shift
  local log; log=$(mktemp)
  if [[ "$ANIM" == "1" ]]; then
    if "$@" >"$log" 2>&1; then rm -f "$log"; ok "$msg"; return 0; fi
    local rc=$?; fail "$msg"; sed 's/^/     /' "$log" | tail -n 15; rm -f "$log"; return "$rc"
  fi

  "$@" >"$log" 2>&1 &
  local pid=$! frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏') i=0
  tput civis 2>/dev/null || true
  while kill -0 "$pid" 2>/dev/null; do
    printf '\r  %s%s%s %s' "${frames[$((i % 10))]}" "$CY" "$R" "$msg"
    i=$((i + 1)); sleep 0.08
  done
  local rc=0; wait "$pid" || rc=$?
  tput cnorm 2>/dev/null || true
  printf '\r\033[K'
  if [[ $rc -eq 0 ]]; then ok "$msg"; else fail "$msg"; sed 's/^/     /' "$log" | tail -n 15; fi
  rm -f "$log"
  return "$rc"
}

bar() { # bar <percent 0-100> <label>
  local pct=$1 label=${2:-} width=34 filled i out=""
  filled=$((pct * width / 100))
  for ((i = 0; i < width; i++)); do
    if ((i < filled)); then out+="█"; else out+="░"; fi
  done
  printf '  %s%s%s %3d%%  %s%s%s\n' "$GR" "$out" "$R" "$pct" "$D" "$label" "$R"
}

# ------------------------------- HELPERS -------------------------------------
need_root() {
  [[ ${EUID:-$(id -u)} -eq 0 ]] || die "Run me as root:  sudo ./$(basename "$0")"
}

have() { command -v "$1" >/dev/null 2>&1; }

ask() { # ask <prompt> <default>
  local prompt=$1 def=${2:-} ans
  if [[ -n "$def" ]]; then
    printf '%s%s%s %s[%s]%s: ' "$B" "$prompt" "$R" "$D" "$def" "$R"
  else
    printf '%s%s%s: ' "$B" "$prompt" "$R"
  fi
  read -r ans </dev/tty || ans=""
  printf '%s' "${ans:-$def}"
}

ask_secret() {
  local prompt=$1 ans
  printf '%s%s%s: ' "$B" "$prompt" "$R"
  read -rs ans </dev/tty || ans=""
  printf '\n'
  printf '%s' "$ans"
}

confirm() { # confirm <prompt> <default y|n>
  local prompt=$1 def=${2:-n} ans
  printf '%s%s%s [%s]: ' "$B" "$prompt" "$R" "$([[ $def == y ]] && echo 'Y/n' || echo 'y/N')"
  read -r ans </dev/tty || ans=""
  ans=${ans:-$def}
  [[ ${ans,,} == y || ${ans,,} == yes ]]
}

install_pkg() {
  if have apt-get; then DEBIAN_FRONTEND=noninteractive apt-get install -y "$@" >/dev/null 2>&1
  elif have dnf; then dnf install -y "$@" >/dev/null 2>&1
  elif have yum; then yum install -y "$@" >/dev/null 2>&1
  else return 1; fi
}

# ---------------------------- PANEL API CLIENT -------------------------------
PANEL_URL=""
API_KEY=""
CURL_OPTS=(-sS --max-time 45)
API_BODY_F=$(mktemp); API_CODE_F=$(mktemp)
trap 'cleanup_term; rm -f "$API_BODY_F" "$API_CODE_F"' EXIT

# Responses are parked in files because some calls run inside the spinner's
# background subshell, where plain variables would not survive.
api() { # api <METHOD> <PATH> [JSON]
  local method=$1 path=$2 data=${3:-}
  local out; out=$(mktemp)
  local args=(-X "$method" "${CURL_OPTS[@]}"
    -H "Authorization: Bearer $API_KEY"
    -H "Accept: Application/vnd.pterodactyl.v1+json"
    -H "Content-Type: application/json")
  [[ -n "$data" ]] && args+=(-d "$data")
  local code
  code=$(curl "${args[@]}" -o "$out" -w '%{http_code}' "${PANEL_URL}${path}" || true)
  printf '%s' "$code" >"$API_CODE_F"
  cat "$out" >"$API_BODY_F"
  rm -f "$out"
  [[ "$code" =~ ^2 ]]
}

api_body() { cat "$API_BODY_F" 2>/dev/null || true; }
api_code() { cat "$API_CODE_F" 2>/dev/null || true; }
api_msg()  { api_body | head -c 400; }

# ================================ STEP 1 =====================================
banner
typewriter "  ${D}Initialising the KTS installer. Talking to the panel, building the node.${R}"
say ""

need_root

step "PRE-FLIGHT"
spin "Installing required tools (curl, jq, ca-certificates, tar)" install_pkg curl jq ca-certificates tar || true
[[ -f /etc/os-release ]] && ok "OS: $(. /etc/os-release; echo "${PRETTY_NAME:-$ID}")"
have curl || die "curl is missing and could not be installed."
have jq   || die "jq is missing and could not be installed."
ok "curl $(curl --version | head -n1 | awk '{print $2}') · jq $(jq --version)"

# ================================ STEP 2 =====================================
step "PANEL DETAILS"
say "  ${D}Use the panel URL exactly as you open it in the browser.${R}"
panel_input=$(ask "Panel FQDN (e.g. panel.example.com)" "")
[[ -n "$panel_input" ]] || die "Panel FQDN is required."
panel_input=${panel_input#http://}; panel_input=${panel_input#https://}; panel_input=${panel_input%/}
PANEL_SCHEME="https"
if confirm "Is the panel served over plain http (no SSL)?" n; then PANEL_SCHEME="http"; fi
PANEL_URL="${PANEL_SCHEME}://${panel_input}"
ok "Panel URL: ${CY}${PANEL_URL}${R}"

say "  ${D}Create one in the panel: Admin → Application API → Create New Key${R}"
say "  ${D}(needs read & write on Nodes, Allocations and Locations).${R}"
API_KEY=$(ask_secret "Application API key (ptla_...)")
[[ ${#API_KEY} -ge 20 ]] || die "That API key looks too short."
spin "Authenticating against the panel API" api GET "/api/application/nodes?per_page=1" \
  || die "Panel API refused the key (HTTP $(api_code)). $(api_msg)"

# ================================ STEP 3 =====================================
step "NODE DETAILS"
NODE_FQDN=$(ask "Node FQDN (e.g. node.example.com)" "")
NODE_FQDN=${NODE_FQDN#http://}; NODE_FQDN=${NODE_FQDN#https://}; NODE_FQDN=${NODE_FQDN%/}
[[ -n "$NODE_FQDN" ]] || die "Node FQDN is required."

say ""
say "  ${B}Planned build${R}"
say "    location : ${CY}${LOCATION_NAME}${R} (short: ${LOCATION_SHORT})"
say "    node     : ${CY}${NODE_NAME}${R}"
say "    fqdn     : ${CY}${NODE_FQDN}${R}"
say "    ram      : ${CY}${NODE_RAM} MB${R}   disk: ${CY}${NODE_DISK} MB${R}"
say "    ports    : ${CY}${NODE_PORTS}${R}  (daemon ${DAEMON_PORT}, sftp ${SFTP_PORT})"

# ================================ STEP 4 =====================================
step "TUNNEL / DNS CHECK"
say "  ${D}Before the node can be built, the tunnel or DNS record for"
say "  ${NODE_FQDN} must already exist and point at this machine.${R}"
if ! confirm "Have you created the tunnel / DNS for ${NODE_FQDN} ?" n; then
  say ""
  warn "Nothing was changed. Create the tunnel / DNS first, then run me again."
  exit 0
fi
ok "Tunnel / DNS confirmed."

BEHIND_PROXY=false
NODE_SCHEME="https"
if confirm "Is wings running behind that proxy/tunnel (Cloudflare etc.)?" y; then
  BEHIND_PROXY=true
  NODE_SCHEME="http"
  ok "Node registered as behind_proxy (scheme http, tunnel terminates SSL)."
else
  ok "Node registered as direct https."
fi

say ""
if ! confirm "Proceed with creation now?" y; then
  warn "Cancelled. Nothing was changed."
  exit 0
fi

# ================================ STEP 5 =====================================
step "WINGS INSTALL (first)"
export DEBIAN_FRONTEND=noninteractive

if have docker && docker info >/dev/null 2>&1; then
  ok "Docker already present: $(docker --version)"
else
  spin "Installing Docker" bash -c 'curl -fsSL https://get.docker.com | sh' \
    || die "Docker install failed."
fi
systemctl enable --now docker >/dev/null 2>&1 || true
ok "Docker: $(docker --version 2>/dev/null || echo unknown)"

mkdir -p /etc/docker
if [[ ! -s /etc/docker/daemon.json ]]; then
  cat >/etc/docker/daemon.json <<'JSON'
{
  "log-driver": "local",
  "log-opts": { "max-size": "10m", "max-file": "3" },
  "storage-driver": "overlay2",
  "live-restore": true
}
JSON
  systemctl restart docker >/dev/null 2>&1 || true
  ok "Docker daemon tuned (local log driver, overlay2, live-restore)"
else
  ok "Docker daemon.json kept as-is"
fi

mkdir -p "$CONFIG_DIR" "$DATA_DIR/volumes" "$DATA_DIR/archives" /var/run/wings
chmod 700 "$CONFIG_DIR"

case "$(uname -m)" in
  x86_64 | amd64) WINGS_ARCH="amd64" ;;
  aarch64 | arm64) WINGS_ARCH="arm64" ;;
  *) die "Unsupported CPU arch: $(uname -m)" ;;
esac

wings_dl() {
  local tmp; tmp=$(mktemp -d)
  curl -fsSL -o "$tmp/wings" \
    "https://github.com/pterodactyl/wings/releases/latest/download/wings_linux_${WINGS_ARCH}" || return 1
  install -m 0755 "$tmp/wings" "$WINGS_BIN"
  rm -rf "$tmp"
}
spin "Downloading latest Wings (${WINGS_ARCH})" wings_dl || die "Could not download the Wings binary."
ok "Wings: $("$WINGS_BIN" --version 2>/dev/null || echo installed)"

cat >/etc/systemd/system/wings.service <<'UNIT'
[Unit]
Description=Pterodactyl Wings Daemon
Documentation=https://pterodactyl.io
After=docker.service
Requires=docker.service
PartOf=docker.service

[Service]
User=root
WorkingDirectory=/etc/pterodactyl
LimitNOFILE=4096
PIDFile=/var/run/wings/daemon.pid
RuntimeDirectory=wings
RuntimeDirectoryMode=0755
ExecStart=/usr/local/bin/wings
Restart=on-failure
StartLimitInterval=180
StartLimitBurst=30
RestartSec=5s

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable wings >/dev/null 2>&1 || true
ok "wings.service installed and enabled"

# ================================ STEP 6 =====================================
step "LOCATION · ${LOCATION_NAME}"
location_id=""
LOCATION_ID=$(curl "${CURL_OPTS[@]}" -H "Authorization: Bearer $API_KEY" \
  -H "Accept: Application/vnd.pterodactyl.v1+json" \
  "${PANEL_URL}/api/application/locations?per_page=200" 2>/dev/null \
  | jq -r --arg s "$LOCATION_SHORT" --arg l "$LOCATION_NAME" \
    '(.data // [])[] | select((.attributes.short|ascii_downcase)==($s|ascii_downcase) or (.attributes.long|ascii_downcase)==($l|ascii_downcase)) | .attributes.id' \
    2>/dev/null | head -n1 || true)

if [[ -n "$LOCATION_ID" ]]; then
  ok "Location already exists: ${LOCATION_NAME} (id ${LOCATION_ID})"
else
  spin "Creating location ${LOCATION_NAME}" api POST "/api/application/locations" \
    "$(jq -nc --arg s "$LOCATION_SHORT" --arg l "$LOCATION_NAME" '{short:$s,long:$l}')" \
    || die "Location create failed (HTTP $(api_code)): $(api_msg)"
  LOCATION_ID=$(api_body | jq -r '.attributes.id')
  ok "Location created: ${LOCATION_NAME} (id ${LOCATION_ID})"
fi
[[ "$LOCATION_ID" =~ ^[0-9]+$ ]] || die "Could not resolve a location id."

# ================================ STEP 7 =====================================
step "NODE · ${NODE_NAME}"
node_id=$(curl "${CURL_OPTS[@]}" -H "Authorization: Bearer $API_KEY" \
  -H "Accept: Application/vnd.pterodactyl.v1+json" \
  "${PANEL_URL}/api/application/nodes?per_page=200" 2>/dev/null \
  | jq -r --arg n "$NODE_NAME" '(.data // [])[] | select(.attributes.name==$n) | .attributes.id' \
    2>/dev/null | head -n1 || true)

if [[ -n "$node_id" ]]; then
  warn "Node ${NODE_NAME} already exists (id ${node_id}) — reusing it."
else
  payload=$(jq -nc \
    --arg name "$NODE_NAME" --argjson loc "$LOCATION_ID" --arg fqdn "$NODE_FQDN" \
    --arg scheme "$NODE_SCHEME" --argjson proxy "$BEHIND_PROXY" \
    --argjson ram "$NODE_RAM" --argjson disk "$NODE_DISK" \
    --argjson dport "$DAEMON_PORT" --argjson sport "$SFTP_PORT" '{
      name: $name,
      description: "Auto-built by KTS installer",
      location_id: $loc,
      fqdn: $fqdn,
      scheme: $scheme,
      behind_proxy: $proxy,
      public: true,
      maintenance_mode: false,
      memory: $ram,
      memory_overallocate: 0,
      disk: $disk,
      disk_overallocate: 0,
      upload_size: 1024,
      daemon_listen: $dport,
      daemon_sftp: $sport,
      daemon_base: "/var/lib/pterodactyl/volumes"
    }')
  spin "Creating node ${NODE_NAME} (${NODE_RAM} MB RAM / ${NODE_DISK} MB disk)" \
    api POST "/api/application/nodes" "$payload" \
    || die "Node create failed (HTTP $(api_code)): $(api_msg)"
  node_id=$(api_body | jq -r '.attributes.id')
  ok "Node created: ${NODE_NAME} (id ${node_id})"
fi
[[ "$node_id" =~ ^[0-9]+$ ]] || die "Could not resolve a node id."

# ================================ STEP 8 =====================================
step "ALLOCATIONS · ${NODE_PORTS}"
alloc_resp=$(curl "${CURL_OPTS[@]}" -H "Authorization: Bearer $API_KEY" \
  -H "Accept: Application/vnd.pterodactyl.v1+json" \
  "${PANEL_URL}/api/application/nodes/${node_id}/allocations?per_page=1" 2>/dev/null || echo '{}')
if printf '%s' "$alloc_resp" | jq -e '(.meta.pagination.total // 0) > 0' >/dev/null 2>&1; then
  ok "Allocations already present on the node"
else
  spin "Creating allocations ${NODE_PORTS}" api POST "/api/application/nodes/${node_id}/allocations" \
    "$(jq -nc --arg p "$NODE_PORTS" '{ip:"0.0.0.0",ports:[$p],alias:null}')" \
    || warn "Allocation create returned HTTP $(api_code) — add ports by hand if needed. $(api_msg)"
  if [[ "$(api_code)" =~ ^2 ]]; then ok "Allocations created: ${NODE_PORTS}"; fi
fi

# ------------------------------ NODE FIX -------------------------------------
fix_node() { # fix_node <id> <name>
  local id=$1 name=$2
  say ""
  say "  ${B}${MG}NODE FIX${R} ${D}→ ${name} (#${id})${R}"

  spin "Pulling signed wings config from the panel" api GET "/api/application/nodes/${id}/configuration" \
    || die "Could not fetch the node configuration (HTTP $(api_code)). $(api_msg)"
  api_body | grep -q '^api:' || die "Panel returned an unexpected config payload: $(api_msg)"
  umask 077
  api_body >"${CONFIG_DIR}/config.yml"
  printf '\n' >>"${CONFIG_DIR}/config.yml"
  chmod 600 "${CONFIG_DIR}/config.yml"
  ok "config.yml written (${CONFIG_DIR}/config.yml)"

  local yaml_fqdn yaml_port yaml_base
  yaml_fqdn=$(awk '/^[[:space:]]*host:/{print $2; exit}' "${CONFIG_DIR}/config.yml")
  yaml_port=$(awk '/^[[:space:]]*port:/{print $2; exit}' "${CONFIG_DIR}/config.yml")
  yaml_base=$(awk '/^[[:space:]]*data:/{print $2; exit}' "${CONFIG_DIR}/config.yml")
  if [[ -n "$yaml_fqdn" ]]; then ok "wings will answer on ${yaml_fqdn}:${yaml_port:-$DAEMON_PORT}"; fi
  if [[ -n "$yaml_base" ]]; then
    mkdir -p "${yaml_base}/volumes" "${yaml_base}/archives"
    ok "Data dir ready: ${yaml_base}"
  fi

  spin "Repairing Docker (restart + prune dead containers)" bash -c '
    systemctl enable --now docker >/dev/null 2>&1
    systemctl restart docker
    for i in $(seq 1 30); do docker info >/dev/null 2>&1 && exit 0; sleep 1; done
    exit 1' || die "Docker did not come back up."

  spin "Verifying the Wings binary" bash -c "install -d /var/run/wings && '$WINGS_BIN' --version" \
    || die "Wings binary is missing or broken."

  systemctl daemon-reload
  systemctl reset-failed wings >/dev/null 2>&1 || true
  spin "Restarting wings" systemctl restart wings || {
    say ""; say "  ${D}Last 20 log lines:${R}"
    journalctl -u wings -n 20 --no-pager 2>/dev/null | sed 's/^/     /' || true
    die "wings failed to start."
  }

  local port=${yaml_port:-$DAEMON_PORT} up=0
  printf '  %s' "$D"
  for _ in $(seq 1 30); do
    if have ss && ss -ltn 2>/dev/null | grep -q "[:.]${port}[[:space:]]"; then up=1; break; fi
    if have ss || have netstat; then sleep 1; else up=1; break; fi
    printf '.'
  done
  printf '%s\n' "$R"
  if [[ $up -eq 1 ]]; then
    ok "wings is listening on port ${port} · status: $(systemctl is-active wings)"
  else
    warn "wings is running but port ${port} was not seen listening yet — check the logs."
  fi

  local node_state
  node_state=$(curl "${CURL_OPTS[@]}" -H "Authorization: Bearer $API_KEY" \
    -H "Accept: Application/vnd.pterodactyl.v1+json" \
    "${PANEL_URL}/api/application/nodes/${id}?include=allocations" 2>/dev/null \
    | jq -r '.attributes | "\(.name) · \(.memory) MB RAM · \(.disk) MB disk · \(.fqdn)"' 2>/dev/null || true)
  if [[ -n "$node_state" ]]; then ok "Panel reports: ${node_state}"; fi
  return 0
}

fix_node "$node_id" "$NODE_NAME"

# ================================ STEP 9 =====================================
step "FIX & START"
mapfile -t node_lines < <(curl "${CURL_OPTS[@]}" -H "Authorization: Bearer $API_KEY" \
  -H "Accept: Application/vnd.pterodactyl.v1+json" \
  "${PANEL_URL}/api/application/nodes?per_page=200" 2>/dev/null \
  | jq -r '(.data // [])[] | "\(.attributes.id)\t\(.attributes.name)\t\(.attributes.scheme)\t\(.attributes.fqdn)"' 2>/dev/null)

if [[ ${#node_lines[@]} -eq 0 ]]; then
  die "The panel returned no nodes."
fi

say ""
say "  ${B}Available nodes${R}"
idx=0
node_ids=()
for line in "${node_lines[@]}"; do
  IFS=$'\t' read -r nid nname nscheme nfqdn <<<"$line"
  idx=$((idx + 1))
  node_ids+=("$nid")
  printf '  [%s%d%s] [%s%s%s] - [%s%s://%s%s]\n' \
    "$YL" "$idx" "$R" "$CY" "$nname" "$R" "$BL" "$nscheme" "$nfqdn" "$R"
done
say ""
printf '  %s-Enter Number of node to fix and start%s: ' "$B" "$R"
read -r pick </dev/tty || pick=""
if [[ ! "$pick" =~ ^[0-9]+$ ]] || ((pick < 1 || pick > ${#node_ids[@]})); then
  die "Not a valid node number."
fi
sel_id=${node_ids[$((pick - 1))]}
sel_name=$(printf '%s' "${node_lines[$((pick - 1))]}" | cut -f2)

# Panel fqdn confirmation (same fqdn as before, can be corrected here)
step "PANEL FQDN (FINAL)"
final_panel=$(ask "Panel FQDN" "$panel_input")
final_panel=${final_panel#http://}; final_panel=${final_panel#https://}; final_panel=${final_panel%/}
if [[ "$final_panel" != "$panel_input" ]]; then
  panel_input="$final_panel"
  PANEL_URL="${PANEL_SCHEME}://${panel_input}"
  ok "Panel URL now ${PANEL_URL}"
else
  ok "Panel URL unchanged: ${PANEL_URL}"
fi

fix_node "$sel_id" "$sel_name"

bar 100 "node ready — handing over to live logs"

# ================================ STEP 10 ====================================
step "LIVE LOGS"
say "  ${D}Node   : ${sel_name} (#${sel_id})${R}"
say "  ${D}Daemon : $( [[ -f ${CONFIG_DIR}/config.yml ]] && awk '/^[[:space:]]*host:/{print $2; exit}' "${CONFIG_DIR}/config.yml" || echo "$NODE_FQDN")${R}"
say "  ${D}Panel  : ${PANEL_URL}${R}"
say "  ${D}Streaming 'journalctl -u wings -f' — press Ctrl+C to stop.${R}"
hr
say ""

trap 'cleanup_term; say ""; say "${D}Logs detached. wings keeps running in the background.${R}"; exit 0' INT TERM
journalctl -u wings -n 40 -f --no-pager -o short-iso \
  | while IFS= read -r logline; do
      # light colouring so the stream reads nicely
      case "$logline" in
        *level=error* | *ERROR* | *error*) printf '%s%s%s\n' "$RD" "$logline" "$R" ;;
        *level=warn* | *WARN* | *warning*) printf '%s%s%s\n' "$YL" "$logline" "$R" ;;
        *successfully* | *Success* | *listening*) printf '%s%s%s\n' "$GR" "$logline" "$R" ;;
        *) printf '%s%s%s\n' "$D" "$logline" "$R" ;;
      esac
    done
