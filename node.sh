#!/usr/bin/env bash
# ==============================================================================
#  PTERODACTYL  ::  KTS ONE-SHOT NODE BUILDER  (panel-local, no API key)
# ------------------------------------------------------------------------------
#  Run this ON THE PANEL VPS as root. It needs no API key: it reads/writes the
#  panel's own database through the panel's own Laravel code, so everything is
#  automatic.
#
#  What it does, in order:
#    1. Animated banner + pre-flight (finds the panel install, php, jq, docker)
#    2. Asks for the NODE fqdn
#    3. Assumes the tunnel / DNS for the node exists (no prompt for it)
#    4. Asks ONE y/N: is wings behind a proxy/tunnel?  (default: no = https)
#    5. Installs Wings + Docker FIRST, then generates a 10-year self-signed
#       certificate in /etc/certs (fullchain.pem + privkey.pem) for wings' TLS
#    6. Creates location "KTS" directly in the panel database
#    7. Creates node "KTS-01"  (RAM 256000 MB, DISK 80000 MB)
#    8. Creates allocations 25565-25600
#    9. Writes /etc/pterodactyl/config.yml straight from the panel (signed)
#   10. NODE FIX: docker network/pool repair (fixes "Pool overlaps"), config
#       verify, wings restart + port check
#   11. Lists nodes:  [1] [KTS-01] - [https://node.example.com]
#       "-Enter Number of node to fix and start:" -> fix + start that node
#   12. Asks/confirms the PANEL fqdn
#   13. Streams live logs (journalctl -u wings -f) in this terminal
#
#  RUN:
#      chmod +x pterodactyl-kts-setup.sh
#      sudo ./pterodactyl-kts-setup.sh
#
#  Overrides:
#      KTS_PANEL_DIR=/var/www/pterodactyl KTS_RAM=256000 KTS_DISK=80000
#      KTS_PORTS=25565-25600 KTS_CERT_DIR=/etc/certs KTS_NO_ANIM=1
# ==============================================================================

set -Eeuo pipefail

# ------------------------------- TUNABLES ------------------------------------
PANEL_DIR="${KTS_PANEL_DIR:-/var/www/pterodactyl}"
LOCATION_NAME="${KTS_LOCATION:-KTS}"
LOCATION_SHORT="${KTS_LOCATION_SHORT:-kts}"
NODE_NAME="${KTS_NODE:-KTS-01}"
NODE_RAM="${KTS_RAM:-256000}"      # MB  (256000 MB = 250 GB)
NODE_DISK="${KTS_DISK:-80000}"     # MB
NODE_PORTS="${KTS_PORTS:-25565-25600}"
CONFIG_DIR="/etc/pterodactyl"
DATA_DIR="/var/lib/pterodactyl"
WINGS_BIN="/usr/local/bin/wings"
ANIM="${KTS_NO_ANIM:-0}"

# ------------------------------- COLOURS -------------------------------------
if [[ -t 1 ]]; then
  R=$'\033[0m'; B=$'\033[1m'; D=$'\033[2m'
  NB=$'\033[38;5;27m'; BL=$'\033[38;5;39m'; IB=$'\033[38;5;75m'
  CY=$'\033[38;5;51m'; GR=$'\033[38;5;46m'
  YL=$'\033[38;5;226m'; RD=$'\033[38;5;196m'
else
  R=""; B=""; D=""; NB=""; BL=""; IB=""; CY=""; GR=""; YL=""; RD=""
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
  printf '%s▌%s %s%s%s\n' "$BL" "$R" "$IB$B" "$*" "$R"
  printf '%s▌%s\n' "$BL" "$R"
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
  local grad=("$NB" "$BL" "$IB" "$CY" "$IB" "$BL")
  say ""
  for i in "${!lines[@]}"; do
    printf '%s%s%s\n' "${grad[$((i % ${#grad[@]}))]}" "${lines[$i]}" "$R"
    [[ "$ANIM" == "1" ]] || sleep 0.05
  done
  printf '  %s%sNODE BUILDER%s %s· panel-local · wings · tls · auto-fix · live logs%s\n' "$IB" "$B" "$R" "$D" "$R"
  hr
}

typewriter() {
  local text=$1 delay=${2:-0.008} i
  if [[ "$ANIM" == "1" ]]; then say "$text"; return 0; fi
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

bar() {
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

# Prompt UI:  TITLE / example line / >> cursor
# Everything except the answer goes to stderr, so "var=$(ask ...)" stays clean.
_prompt_head() { # <title> <example> <default label>
  local title=$1 example=${2:-} def=${3:-}
  {
    printf '\n  %s%s%s\n' "$BL$B" "$title" "$R"
    if [[ -n "$example" ]]; then
      printf '  %s%s%s\n' "$D" "$example" "$R"
    fi
    if [[ -n "$def" ]]; then
      printf '  %s%senter = %s%s\n' "$D" "$IB" "$def" "$R"
    fi
  } >&2
}

ask() { # ask <title> <example> [default]
  local title=$1 example=${2:-} def=${3:-} ans
  _prompt_head "$title" "$example" "$def"
  printf '  %s%s>>%s ' "$BL$B" "$BL$B" "$R" >&2
  read -r ans </dev/tty || ans=""
  printf '%s' "${ans:-$def}"
}

confirm() { # confirm <title> <question> [default]
  local title=$1 question=${2:-} def=${3:-n} ans hint
  if [[ $def == y ]]; then hint='Y/n'; else hint='y/N'; fi
  _prompt_head "$title" "$question" ""
  printf '  %s%s>>%s %s[%s]%s ' "$BL$B" "$BL$B" "$R" "$D" "$hint" "$R" >&2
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

# --------------------------------- TLS ---------------------------------------
CERT_DIR="${KTS_CERT_DIR:-/etc/certs}"
CERT_KEY="$CERT_DIR/privkey.pem"
CERT_FULLCHAIN="$CERT_DIR/fullchain.pem"

make_selfsigned_cert() {
  mkdir -p "$CERT_DIR" || return 1
  (
    cd "$CERT_DIR" || exit 1
    openssl req -new -newkey rsa:4096 -days 3650 -nodes -x509 \
      -subj "/C=NA/ST=NA/L=NA/O=NA/CN=Generic SSL Certificate" \
      -keyout privkey.pem \
      -out fullchain.pem
  ) >/dev/null 2>&1 || return 1
  chmod 600 "$CERT_KEY" 2>/dev/null || true
  chmod 644 "$CERT_FULLCHAIN" 2>/dev/null || true
  [[ -s "$CERT_KEY" && -s "$CERT_FULLCHAIN" ]]
}

# ================================ STEP 0 =====================================
banner
typewriter "  ${D}Panel-local mode: no API key. Reading the panel database directly.${R}"
say ""

need_root
export DEBIAN_FRONTEND=noninteractive

step "PRE-FLIGHT"
spin "Installing required tools (jq, openssl, ca-certificates, curl, tar)" \
  install_pkg jq openssl ca-certificates curl tar || true
have jq || die "jq is missing and could not be installed."
have openssl || die "openssl is missing and could not be installed."
ok "jq $(jq --version)"
ok "openssl $(openssl version 2>/dev/null | awk '{print $2}')"

# find the panel
if [[ -f "$PANEL_DIR/artisan" ]]; then
  ok "Panel found: ${PANEL_DIR}"
else
  warn "No panel at ${PANEL_DIR}"
  for c in /var/www/pterodactyl /var/www/html/pterodactyl /srv/pterodactyl /var/www/pterodactyl-panel; do
    if [[ -f "$c/artisan" ]]; then PANEL_DIR="$c"; ok "Panel found: ${PANEL_DIR}"; break; fi
  done
fi
if [[ ! -f "$PANEL_DIR/artisan" ]]; then
  alt=$(ask "PANEL DIRECTORY" "Full path to the panel folder" "/var/www/pterodactyl")
  PANEL_DIR=${alt%/}
  [[ -f "$PANEL_DIR/artisan" ]] || die "No panel (artisan) at $PANEL_DIR"
fi

have php || die "PHP CLI not found. Install php-cli (the panel host normally has it)."
ok "PHP $(php -r 'echo PHP_VERSION;')"

PANEL_USER=$(stat -c '%U' "$PANEL_DIR" 2>/dev/null || echo www-data)
ok "Panel runs as user: ${PANEL_USER}"

PANEL_RUNNER=""
if have runuser; then PANEL_RUNNER="runuser"
elif have sudo; then PANEL_RUNNER="sudo"
else warn "Neither runuser nor sudo found — the panel bridge will run as root."
fi

# panel URL from .env (used for display + wings 'remote')
PANEL_ENV_URL=""
if [[ -f "$PANEL_DIR/.env" ]]; then
  PANEL_ENV_URL=$(grep -E '^APP_URL=' "$PANEL_DIR/.env" 2>/dev/null | head -n1 | cut -d= -f2- | tr -d '"' || true)
fi

# ================================ STEP 1 =====================================
step "PANEL DETAILS"
panel_input=$(ask "PANEL FQDN" "e.g. panel.example.com" "${PANEL_ENV_URL:-}")
[[ -n "$panel_input" ]] || die "Panel FQDN is required."
panel_input=${panel_input#http://}; panel_input=${panel_input#https://}; panel_input=${panel_input%/}
PANEL_SCHEME="https"
if confirm "PANEL PROTOCOL" "Is the panel served over plain http (no SSL)?" n; then PANEL_SCHEME="http"; fi
PANEL_URL="${PANEL_SCHEME}://${panel_input}"
ok "Panel URL: ${CY}${PANEL_URL}${R}"

# ================================ STEP 2 =====================================
step "NODE DETAILS"
NODE_FQDN=$(ask "NODE FQDN" "e.g. wings.example.com" "")
NODE_FQDN=${NODE_FQDN#http://}; NODE_FQDN=${NODE_FQDN#https://}; NODE_FQDN=${NODE_FQDN%/}
[[ -n "$NODE_FQDN" ]] || die "Node FQDN is required."

say ""
say "  ${B}Planned build${R}"
say "    location : ${CY}${LOCATION_NAME}${R} (short: ${LOCATION_SHORT})"
say "    node     : ${CY}${NODE_NAME}${R}"
say "    fqdn     : ${CY}${NODE_FQDN}${R}"
say "    ram      : ${CY}${NODE_RAM} MB${R}   disk: ${CY}${NODE_DISK} MB${R}"
say "    ports    : ${CY}${NODE_PORTS}${R}"
say "    database : ${CY}${PANEL_DIR}${R}"

# ================================ STEP 3 =====================================
step "DNS / PROXY"
ok "DNS for ${NODE_FQDN} is assumed to point at this machine."

BEHIND_PROXY=false
NODE_SCHEME="https"
if confirm "PROXY MODE" "Is wings behind a proxy/tunnel (Cloudflare etc.)?" n; then
  BEHIND_PROXY=true
  NODE_SCHEME="http"
  ok "Node registered behind_proxy (the tunnel terminates SSL)."
else
  ok "Node registered as direct https — a self-signed certificate will be created."
fi

say ""
if ! confirm "CREATE NODE" "Proceed with creation now?" y; then
  warn "Cancelled. Nothing was changed."
  exit 0
fi

# ==================== DOCKER NETWORK / POOL HELPERS ==========================
# Wings always wants its container network (pterodactyl_nw) on 172.18.0.0/16.
# If that range is already taken by a leftover wings network, a compose stack or
# Docker's own automatic pool, wings dies with:
#   failed to configure docker environment ... Pool overlaps with other one
WINGS_NET_NAME="pterodactyl_nw"
WINGS_SUBNET_DEFAULT="172.18.0.0/16"
WINGS_SUBNET_CANDIDATES="172.31.0.0/24 172.30.0.0/24 172.29.0.0/24 10.250.0.0/24 10.251.0.0/24 10.252.0.0/24 10.253.0.0/24 10.254.0.0/24"
DOCKER_DAEMON_CHANGED=0

ensure_docker_daemon() {
  local f=/etc/docker/daemon.json before
  DOCKER_DAEMON_CHANGED=0
  mkdir -p /etc/docker
  before=$(mktemp)
  if [[ -f $f ]]; then cp "$f" "$before" 2>/dev/null || : >"$before"; else : >"$before"; fi

  if [[ ! -s $f ]]; then
    cat >"$f" <<'JSON'
{
  "log-driver": "local",
  "log-opts": { "max-size": "10m", "max-file": "3" },
  "storage-driver": "overlay2",
  "live-restore": true,
  "default-address-pools": [
    { "base": "10.200.0.0/16", "size": 24 },
    { "base": "10.201.0.0/16", "size": 24 }
  ]
}
JSON
  elif have jq; then
    if jq '. + {
          "log-driver": (. ["log-driver"] // "local"),
          "default-address-pools": [
            { "base": "10.200.0.0/16", "size": 24 },
            { "base": "10.201.0.0/16", "size": 24 }
          ]
        }' "$f" >"$f.kts" 2>/dev/null; then
      mv "$f.kts" "$f"
    else
      rm -f "$f.kts"
    fi
    # a docker0 bridge sitting inside the wings range is the same conflict
    if grep -q '172\.18\.' "$f" 2>/dev/null; then
      if jq '.bip = "172.17.0.1/16"' "$f" >"$f.kts" 2>/dev/null; then
        mv "$f.kts" "$f"
      else
        rm -f "$f.kts"
      fi
    fi
  fi

  cmp -s "$before" "$f" || DOCKER_DAEMON_CHANGED=1
  rm -f "$before"
  return 0
}

docker_wait() {
  systemctl enable docker >/dev/null 2>&1 || true
  local i
  for i in $(seq 1 40); do
    if docker info >/dev/null 2>&1; then return 0; fi
    sleep 1
  done
  return 1
}

net_prefix_of() { # 172.18.0.0/16 -> "172.18."   172.31.0.0/24 -> "172.31.0."
  local base=${1%/*} bits=${1#*/}
  if [[ ${bits:-24} -le 16 ]]; then
    printf '%s.' "$(printf '%s' "$base" | cut -d. -f1-2)"
  else
    printf '%s.' "$(printf '%s' "$base" | cut -d. -f1-3)"
  fi
}

gateway_for() { printf '%s.1' "$(printf '%s' "${1%/*}" | cut -d. -f1-3)"; }

subnet_in_use() { # host addresses, routes and existing docker networks
  local cidr=$1 pfx re
  [[ -n "$cidr" ]] || return 1
  pfx=$(net_prefix_of "$cidr")
  [[ -n "$pfx" ]] || return 1
  re=${pfx//./\\.}
  ip -o addr show 2>/dev/null | grep -Eq "inet ${re}" && return 0
  ip -o route show 2>/dev/null | grep -Eq "${re}" && return 0
  if docker network ls -q 2>/dev/null | grep -q .; then
    docker network inspect $(docker network ls -q 2>/dev/null) 2>/dev/null \
      | grep -Eq "\"Subnet\": \"${re}" && return 0
  fi
  return 1
}

pick_wings_subnet() {
  local c
  for c in $WINGS_SUBNET_CANDIDATES; do
    if ! subnet_in_use "$c"; then printf '%s' "$c"; return 0; fi
  done
  printf '%s' "10.254.0.0/24"
}

strip_docker_block() { # drop any existing top-level docker: block
  awk '
    /^docker:[[:space:]]*$/ { skip = 1; next }
    skip && /^[A-Za-z_][A-Za-z0-9_]*:/ { skip = 0 }
    skip { next }
    { print }
  ' "$1"
}

apply_docker_network() { # <config.yml> <subnet> <gateway>
  local cfg=$1 subnet=$2 gw=$3 tmp
  [[ -f "$cfg" ]] || return 1
  tmp=$(mktemp)
  strip_docker_block "$cfg" >"$tmp" 2>/dev/null || return 1
  cat >>"$tmp" <<YAML
docker:
  network:
    interface: ${gw}
    name: ${WINGS_NET_NAME}
    network_mode: ${WINGS_NET_NAME}
    driver: bridge
    is_internal: false
    enable_icc: true
    network_mtu: 1500
    interfaces:
      v4:
        subnet: ${subnet}
        gateway: ${gw}
YAML
  umask 077
  install -m 0600 "$tmp" "$cfg" || { rm -f "$tmp"; return 1; }
  rm -f "$tmp"
  return 0
}

# Remove the overlap, then prove wings can claim its subnet.
repair_docker_network() {
  local cfg="$CONFIG_DIR/config.yml"
  WINGS_V4_SUBNET=""; WINGS_V4_GATEWAY=""; WINGS_V4_CHANGED=0; WINGS_V4_OLD=""

  systemctl stop wings >/dev/null 2>&1 || true
  ensure_docker_daemon || true
  systemctl restart docker >/dev/null 2>&1 || true
  docker_wait || return 1

  # leftover wings networks from earlier failed starts are the usual culprit
  docker network rm "$WINGS_NET_NAME" pterodactyl0 >/dev/null 2>&1 || true
  docker network prune -f >/dev/null 2>&1 || true

  local subnet gw
  subnet=$(awk '/^[[:space:]]+subnet:[[:space:]]*[0-9]/{print $2; exit}' "$cfg" 2>/dev/null || true)
  [[ -n "$subnet" ]] || subnet="$WINGS_SUBNET_DEFAULT"
  gw=$(gateway_for "$subnet")

  if [[ ! -f "$cfg" ]]; then
    WINGS_V4_SUBNET="$subnet"; WINGS_V4_GATEWAY="$gw"
    return 0
  fi

  local probe="kts-netcheck-$$" cand cgw found=0
  if subnet_in_use "$subnet" \
     || ! docker network create --driver bridge --subnet "$subnet" --gateway "$gw" "$probe" >/dev/null 2>&1; then
    WINGS_V4_OLD="$subnet"
    for cand in $WINGS_SUBNET_CANDIDATES; do
      cgw=$(gateway_for "$cand")
      if subnet_in_use "$cand"; then continue; fi
      if docker network create --driver bridge --subnet "$cand" --gateway "$cgw" "$probe" >/dev/null 2>&1; then
        apply_docker_network "$cfg" "$cand" "$cgw" || return 1
        subnet="$cand"; gw="$cgw"; WINGS_V4_CHANGED=1; found=1
        break
      fi
    done
    [[ $found -eq 1 ]] || return 1
  fi
  docker network rm "$probe" >/dev/null 2>&1 || true

  WINGS_V4_SUBNET="$subnet"; WINGS_V4_GATEWAY="$gw"
  return 0
}

# ================================ STEP 4 =====================================
step "WINGS INSTALL (first)"

if have docker && docker info >/dev/null 2>&1; then
  ok "Docker already present: $(docker --version)"
else
  spin "Installing Docker" bash -c 'curl -fsSL https://get.docker.com | sh' \
    || die "Docker install failed."
fi
systemctl enable --now docker >/dev/null 2>&1 || true
ok "Docker: $(docker --version 2>/dev/null || echo unknown)"

ensure_docker_daemon || true
if [[ "$DOCKER_DAEMON_CHANGED" == "1" ]]; then
  systemctl restart docker >/dev/null 2>&1 || true
  ok "Docker daemon tuned (pools moved off 172.18.0.0/16)"
else
  ok "Docker daemon.json kept as-is"
fi
docker_wait || die "Docker did not start."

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
ok "Wings binary installed: ${WINGS_BIN} ($(du -h "$WINGS_BIN" 2>/dev/null | cut -f1))"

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

# --------------------------- TLS CERTIFICATE --------------------------------
step "TLS CERTIFICATE"
spin "Generating a 10-year self-signed certificate in ${CERT_DIR}" make_selfsigned_cert \
  || die "openssl could not create the certificate in ${CERT_DIR}"
ok "fullchain : ${CERT_FULLCHAIN}"
ok "privkey   : ${CERT_KEY}"

# ===================== PANEL BRIDGE (PHP, no API key) ========================
HELPER="/tmp/kts-panel-$$.php"
PANEL_JSON_F=$(mktemp)
cleanup_all() {
  cleanup_term
  rm -f "$HELPER" "$PANEL_JSON_F" /tmp/kts-wings-* 2>/dev/null || true
}
trap cleanup_all EXIT

cat >"$HELPER" <<'PHP'
<?php
declare(strict_types=1);

use Pterodactyl\Models\Allocation;
use Pterodactyl\Models\Location;
use Pterodactyl\Models\Node;
use Pterodactyl\Services\Locations\LocationCreationService;
use Pterodactyl\Services\Nodes\NodeCreationService;
use Symfony\Component\Yaml\Yaml;

$mode = $argv[1] ?? '';
$args = json_decode($argv[2] ?? '{}', true);
if (!is_array($args)) {
    $args = [];
}
// passed explicitly because runuser/sudo do not keep the caller's environment
$panelDir = (string) ($args['panel_dir'] ?? (getenv('KTS_PANEL_DIR') ?: '/var/www/pterodactyl'));

function result(array $data): void
{
    echo json_encode($data, JSON_UNESCAPED_SLASHES), PHP_EOL;
    exit(empty($data['ok']) ? 1 : 0);
}

function yaml_for(Node $node): string
{
    if (method_exists($node, 'getYamlConfiguration')) {
        return (string) $node->getYamlConfiguration();
    }
    $cfg = $node->getConfiguration();
    if (is_array($cfg)) {
        return Yaml::dump($cfg, 4, 2, Yaml::DUMP_EMPTY_ARRAY_AS_SEQUENCE);
    }
    return (string) $cfg;
}

function port_list(string $spec): array
{
    $ports = [];
    if (preg_match('/^\s*(\d+)\s*-\s*(\d+)\s*$/', $spec, $m)) {
        $from = max(1024, (int) $m[1]);
        $to   = min(65535, (int) $m[2]);
        for ($p = $from; $p <= $to; $p++) {
            $ports[] = $p;
        }
    } elseif (ctype_digit(trim($spec))) {
        $ports[] = (int) trim($spec);
    }
    return $ports;
}

try {
    require $panelDir . '/vendor/autoload.php';
    /** @var \Illuminate\Foundation\Application $app */
    $app = require $panelDir . '/bootstrap/app.php';
    $app->make(\Illuminate\Contracts\Console\Kernel::class)->bootstrap();

    if ($mode === 'create') {
        $locName  = $args['location']['name'] ?? 'KTS';
        $locShort = $args['location']['short'] ?? 'kts';

        $location = Location::query()
            ->where('short', $locShort)
            ->orWhere('long', $locName)
            ->first();
        if (!$location) {
            $location = $app->make(LocationCreationService::class)->handle([
                'short' => $locShort,
                'long'  => $locName,
            ]);
        }

        $nodeName = (string) ($args['node']['name'] ?? 'KTS-01');
        $node     = Node::query()->where('name', $nodeName)->first();
        $created  = false;

        if (!$node) {
            $node = $app->make(NodeCreationService::class)->handle([
                'name'               => $nodeName,
                'description'        => 'Auto-built by KTS installer',
                'location_id'        => $location->id,
                'fqdn'               => (string) $args['node']['fqdn'],
                'scheme'             => (string) ($args['node']['scheme'] ?? 'https'),
                'behind_proxy'       => (bool) ($args['node']['behind_proxy'] ?? false),
                'public'             => true,
                'maintenance_mode'   => false,
                'memory'             => (int) ($args['node']['memory'] ?? 256000),
                'memory_overallocate'=> 0,
                'disk'               => (int) ($args['node']['disk'] ?? 80000),
                'disk_overallocate'  => 0,
                'upload_size'        => 1024,
            ]);
            $created = true;
        }

        $added = 0;
        if ($node->allocations()->count() === 0) {
            foreach (port_list((string) ($args['ports'] ?? '25565-25600')) as $p) {
                Allocation::firstOrCreate([
                    'node_id' => $node->id,
                    'ip'      => '0.0.0.0',
                    'port'    => $p,
                ]);
                $added++;
            }
        }

        $outPath = (string) ($args['config_out'] ?? '');
        if ($outPath !== '') {
            file_put_contents($outPath, yaml_for($node) . "\n");
        }

        result([
            'ok'           => true,
            'location'     => ['id' => $location->id, 'long' => $location->long, 'short' => $location->short],
            'node'         => [
                'id'      => $node->id,
                'name'    => $node->name,
                'fqdn'    => $node->fqdn,
                'scheme'  => $node->scheme,
                'memory'  => $node->memory,
                'disk'    => $node->disk,
                'behind_proxy' => (bool) $node->behind_proxy,
            ],
            'created_node' => $created,
            'allocations'  => $node->allocations()->count(),
            'allocations_added' => $added,
            'config'       => $outPath,
        ]);
    }

    if ($mode === 'list') {
        $rows = Node::query()->orderBy('id')->get(['id', 'name', 'scheme', 'fqdn'])
            ->map(fn (Node $n) => [
                'id'     => $n->id,
                'name'   => $n->name,
                'scheme' => $n->scheme,
                'fqdn'   => $n->fqdn,
            ])->all();

        result(['ok' => true, 'nodes' => $rows]);
    }

    if ($mode === 'config') {
        $id   = (int) ($args['node_id'] ?? 0);
        $node = Node::query()->findOrFail($id);
        $out  = (string) ($args['config_out'] ?? '');
        if ($out === '') {
            result(['ok' => false, 'error' => 'config_out missing']);
        }
        file_put_contents($out, yaml_for($node) . "\n");
        result(['ok' => true, 'node' => ['id' => $node->id, 'name' => $node->name], 'config' => $out]);
    }

    result(['ok' => false, 'error' => 'unknown mode: ' . $mode]);
} catch (\Throwable $e) {
    result(['ok' => false, 'error' => $e->getMessage()]);
}
PHP
chmod 0644 "$HELPER"

panel_php() { # panel_php <mode> <json>  -> JSON lands in $PANEL_JSON_F
  local mode=$1 payload=$2
  local cmd=(php -d display_errors=stderr -d error_reporting=E_ALL "$HELPER" "$mode" "$payload")
  case "$PANEL_RUNNER" in
    runuser)
      runuser -u "$PANEL_USER" -- "${cmd[@]}" >"$PANEL_JSON_F" 2>/dev/null
      ;;
    sudo)
      sudo -n -u "$PANEL_USER" -- "${cmd[@]}" >"$PANEL_JSON_F" 2>/dev/null
      ;;
    *)
      "${cmd[@]}" >"$PANEL_JSON_F" 2>/dev/null
      ;;
  esac
}

json_get() { jq -r "$1" "$PANEL_JSON_F" 2>/dev/null; }

# ================================ STEP 5 =====================================
step "LOCATION · NODE · ALLOCATIONS"
create_payload=$(jq -nc \
  --arg ln "$LOCATION_NAME" --arg ls "$LOCATION_SHORT" \
  --arg nn "$NODE_NAME" --arg fqdn "$NODE_FQDN" --arg scheme "$NODE_SCHEME" \
  --argjson proxy "$BEHIND_PROXY" --argjson ram "$NODE_RAM" --argjson disk "$NODE_DISK" \
  --arg ports "$NODE_PORTS" --arg pd "$PANEL_DIR" '{
    panel_dir: $pd,
    location: { name: $ln, short: $ls },
    node: { name: $nn, fqdn: $fqdn, scheme: $scheme, behind_proxy: $proxy,
            memory: $ram, disk: $disk },
    ports: $ports
  }')

if ! spin "Creating ${LOCATION_NAME} + ${NODE_NAME} (${NODE_RAM} MB RAM / ${NODE_DISK} MB disk) and allocations" \
      panel_php create "$create_payload"; then
  err=$(json_get '.error')
  say ""
  die "Panel said: ${err:-unknown error}"
fi

LOC_ID=$(json_get '.location.id')
NODE_ID=$(json_get '.node.id')
CREATED=$(json_get '.created_node')
ALLOCS=$(json_get '.allocations')
ADDED=$(json_get '.allocations_added')

ok "Location: $(json_get '.location.long') (id ${LOC_ID}, short $(json_get '.location.short'))"
if [[ "$CREATED" == "true" ]]; then
  ok "Node created: ${NODE_NAME} (id ${NODE_ID})"
else
  warn "Node ${NODE_NAME} already existed (id ${NODE_ID}) — reused"
fi
ok "Node limits: $(json_get '.node.memory') MB RAM · $(json_get '.node.disk') MB disk · $(json_get '.node.scheme')://$(json_get '.node.fqdn')"
ok "Allocations on node: ${ALLOCS} (added ${ADDED})"

[[ "$NODE_ID" =~ ^[0-9]+$ ]] || die "Panel did not return a node id."

# ------------------------------ NODE FIX -------------------------------------
install_config() { # install_config <yaml tmp>
  local src=$1
  [[ -s "$src" ]] || return 1
  grep -q '^api:' "$src" || return 1
  umask 077
  install -m 0600 "$src" "$CONFIG_DIR/config.yml"
  return 0
}

# the panel signs the config with letsencrypt paths; use the self-signed pair
point_ssl_at_selfsigned() {
  local cfg="$CONFIG_DIR/config.yml" tmp
  [[ -f "$cfg" ]] || return 1
  tmp=$(mktemp)
  sed -E \
    -e "s|^([[:space:]]*)cert:.*|\1cert: ${CERT_FULLCHAIN}|" \
    -e "s|^([[:space:]]*)key:.*|\1key: ${CERT_KEY}|" \
    "$cfg" >"$tmp" || { rm -f "$tmp"; return 1; }
  umask 077
  install -m 0600 "$tmp" "$cfg" || { rm -f "$tmp"; return 1; }
  rm -f "$tmp"
  return 0
}

fix_node() { # fix_node <id> <name>
  local id=$1 name=$2
  say ""
  say "  ${IB}${B}NODE FIX${R} ${D}→ ${name} (#${id})${R}"

  local tmp; tmp=$(mktemp /tmp/kts-wings-XXXXXX); chmod 666 "$tmp"
  if ! spin "Generating signed wings config from the panel database" \
        panel_php config "$(jq -nc --argjson id "$id" --arg out "$tmp" --arg pd "$PANEL_DIR" '{panel_dir:$pd, node_id:$id, config_out:$out}')"; then
    rm -f "$tmp"
    die "Could not generate the config: $(json_get '.error')"
  fi
  if ! install_config "$tmp"; then
    rm -f "$tmp"
    die "The panel returned an unexpected config payload."
  fi
  rm -f "$tmp"
  ok "config.yml written (${CONFIG_DIR}/config.yml)"

  local port base ssl_enabled
  port=$(awk '/^[[:space:]]*port:/{print $2; exit}' "$CONFIG_DIR/config.yml")
  base=$(awk '/^[[:space:]]*data:/{print $2; exit}' "$CONFIG_DIR/config.yml")
  ssl_enabled=$(awk '/^[[:space:]]*enabled:/{print $2; exit}' "$CONFIG_DIR/config.yml")
  if [[ -n "$port" ]]; then ok "wings will answer on port ${port}"; fi
  if [[ -n "$base" ]]; then
    mkdir -p "${base}/volumes" "${base}/archives"
    ok "Data dir ready: ${base}"
  fi
  if [[ "$ssl_enabled" == "true" ]]; then
    if [[ ! -s "$CERT_FULLCHAIN" || ! -s "$CERT_KEY" ]]; then
      make_selfsigned_cert || die "Could not create the certificate in ${CERT_DIR}"
    fi
    point_ssl_at_selfsigned || warn "Could not point the ssl block at ${CERT_DIR}"
    ok "TLS: ${CERT_FULLCHAIN} + ${CERT_KEY}"
  else
    ok "TLS: disabled on this node (proxy mode)"
  fi

  say "  ${D}Repairing Docker networking (address pools + stale networks)…${R}"
  if ! repair_docker_network; then
    die "Docker networking could not be repaired — run: docker network prune -f && systemctl restart docker"
  fi
  if [[ "${WINGS_V4_CHANGED:-0}" == "1" ]]; then
    warn "Docker pool ${WINGS_V4_OLD} was already taken → wings switched to ${WINGS_V4_SUBNET}"
  fi
  if [[ -n "${WINGS_V4_SUBNET:-}" ]]; then
    ok "wings network: ${WINGS_NET_NAME} · ${WINGS_V4_SUBNET} · gateway ${WINGS_V4_GATEWAY}"
  fi

  # wings has no --version flag; --help is the only safe way to prove it runs
  spin "Verifying the Wings binary" bash -c "install -d /var/run/wings && test -x '$WINGS_BIN' && '$WINGS_BIN' --help >/dev/null 2>&1" \
    || die "Wings binary is missing or broken."

  systemctl daemon-reload
  systemctl reset-failed wings >/dev/null 2>&1 || true
  if ! spin "Starting wings" systemctl restart wings; then
    warn "wings did not start — repairing docker networking and retrying once"
    repair_docker_network || true
    systemctl reset-failed wings >/dev/null 2>&1 || true
    if ! spin "Starting wings (retry)" systemctl restart wings; then
      say ""; say "  ${D}Last 25 log lines:${R}"
      journalctl -u wings -n 25 --no-pager 2>/dev/null | sed 's/^/     /' || true
      die "wings failed to start."
    fi
  fi

  local up=0
  for _ in $(seq 1 30); do
    if have ss && ss -ltn 2>/dev/null | grep -q "[:.]${port:-8080}[[:space:]]"; then up=1; break; fi
    if have ss; then sleep 1; else up=1; break; fi
    printf '.'
  done
  printf '\n'
  if [[ $up -eq 1 ]]; then
    ok "wings is listening on port ${port:-8080} · status: $(systemctl is-active wings)"
  else
    warn "wings is running but port ${port:-8080} was not seen listening yet — check the logs."
  fi
  return 0
}

fix_node "$NODE_ID" "$NODE_NAME"

# ================================ STEP 6 =====================================
step "FIX & START"
if ! spin "Reading nodes from the panel database" panel_php list "$(jq -nc --arg pd "$PANEL_DIR" '{panel_dir:$pd}')"; then
  die "Could not read nodes: $(json_get '.error')"
fi

mapfile -t node_ids < <(jq -r '.nodes[].id' "$PANEL_JSON_F")
mapfile -t node_names < <(jq -r '.nodes[].name' "$PANEL_JSON_F")
mapfile -t node_urls < <(jq -r '.nodes[] | "\(.scheme)://\(.fqdn)"' "$PANEL_JSON_F")

[[ ${#node_ids[@]} -gt 0 ]] || die "The panel has no nodes."

say ""
say "  ${B}Available nodes${R}"
for i in "${!node_ids[@]}"; do
  printf '  [%s%d%s] [%s%s%s] - [%s%s%s]\n' \
    "$YL" "$((i + 1))" "$R" "$CY" "${node_names[$i]}" "$R" "$BL" "${node_urls[$i]}" "$R"
done
say ""
printf '  %s-Enter Number of node to fix and start%s: ' "$B" "$R"
read -r pick </dev/tty || pick=""
if [[ ! "$pick" =~ ^[0-9]+$ ]] || ((pick < 1 || pick > ${#node_ids[@]})); then
  die "Not a valid node number."
fi
SEL_ID=${node_ids[$((pick - 1))]}
SEL_NAME=${node_names[$((pick - 1))]}

# panel fqdn — same one as before, confirm or correct
step "PANEL FQDN (FINAL)"
final_panel=$(ask "PANEL FQDN (FINAL)" "e.g. panel.example.com" "$panel_input")
final_panel=${final_panel#http://}; final_panel=${final_panel#https://}; final_panel=${final_panel%/}
if [[ "$final_panel" != "$panel_input" ]]; then
  panel_input="$final_panel"
  PANEL_URL="${PANEL_SCHEME}://${panel_input}"
  ok "Panel URL now ${PANEL_URL}"
else
  ok "Panel URL unchanged: ${PANEL_URL}"
fi

fix_node "$SEL_ID" "$SEL_NAME"

bar 100 "node ready — handing over to live logs"

# ================================ STEP 7 =====================================
step "LIVE LOGS"
say "  ${D}Node   : ${SEL_NAME} (#${SEL_ID})${R}"
say "  ${D}Panel  : ${PANEL_URL}${R}"
say "  ${D}Streaming 'journalctl -u wings -f' — press Ctrl+C to stop.${R}"
hr
say ""

trap 'cleanup_all; say ""; say "${D}Logs detached. wings keeps running in the background.${R}"; exit 0' INT TERM
journalctl -u wings -n 40 -f --no-pager -o short-iso \
  | while IFS= read -r logline; do
      case "$logline" in
        *level=error* | *ERROR* | *error*) printf '%s%s%s\n' "$RD" "$logline" "$R" ;;
        *level=warn* | *WARN* | *warning*) printf '%s%s%s\n' "$YL" "$logline" "$R" ;;
        *successfully* | *Success* | *listening*) printf '%s%s%s\n' "$GR" "$logline" "$R" ;;
        *) printf '%s%s%s\n' "$D" "$logline" "$R" ;;
      esac
    done
