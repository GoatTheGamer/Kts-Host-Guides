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
#    3. Asks whether the tunnel / DNS is already created (y/N) - y continues
#    4. y/N to proceed
#    5. Installs Wings + Docker FIRST
#    6. Creates location "KTS" directly in the panel database
#    7. Creates node "KTS-01"  (RAM 256000 MB, DISK 80000 MB)
#    8. Creates allocations 25565-25600
#    9. Writes /etc/pterodactyl/config.yml straight from the panel (signed)
#   10. NODE FIX: docker repair, config verify, wings restart + port check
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
#      KTS_PORTS=25565-25600 KTS_NO_ANIM=1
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
  printf '  %s%sNODE BUILDER · panel-local · wings · auto-fix · live logs%s\n' "$D" "$B" "$R"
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

ask() {
  local prompt=$1 def=${2:-} ans
  if [[ -n "$def" ]]; then
    printf '%s%s%s %s[%s]%s: ' "$B" "$prompt" "$R" "$D" "$def" "$R"
  else
    printf '%s%s%s: ' "$B" "$prompt" "$R"
  fi
  read -r ans </dev/tty || ans=""
  printf '%s' "${ans:-$def}"
}

confirm() {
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

# ================================ STEP 0 =====================================
banner
typewriter "  ${D}Panel-local mode: no API key. Reading the panel database directly.${R}"
say ""

need_root
export DEBIAN_FRONTEND=noninteractive

step "PRE-FLIGHT"
spin "Installing required tools (jq, ca-certificates, curl, tar)" install_pkg jq ca-certificates curl tar || true
have jq || die "jq is missing and could not be installed."
ok "jq $(jq --version)"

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
  alt=$(ask "Full path to the panel folder" "/var/www/pterodactyl")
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
panel_input=$(ask "Panel FQDN (e.g. panel.example.com)" "${PANEL_ENV_URL:-}")
[[ -n "$panel_input" ]] || die "Panel FQDN is required."
panel_input=${panel_input#http://}; panel_input=${panel_input#https://}; panel_input=${panel_input%/}
PANEL_SCHEME="https"
if confirm "Is the panel served over plain http (no SSL)?" n; then PANEL_SCHEME="http"; fi
PANEL_URL="${PANEL_SCHEME}://${panel_input}"
ok "Panel URL: ${CY}${PANEL_URL}${R}"

# ================================ STEP 2 =====================================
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
say "    ports    : ${CY}${NODE_PORTS}${R}"
say "    database : ${CY}${PANEL_DIR}${R}"

# ================================ STEP 3 =====================================
step "TUNNEL / DNS CHECK"
say "  ${D}The tunnel or DNS record for ${NODE_FQDN} must already point"
say "  at this machine before the node can be reached.${R}"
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
  ok "Node will be registered as behind_proxy (tunnel terminates SSL)."
else
  ok "Node will be registered as direct https (needs a real certificate)."
fi

say ""
if ! confirm "Proceed with creation now?" y; then
  warn "Cancelled. Nothing was changed."
  exit 0
fi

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

fix_node() { # fix_node <id> <name>
  local id=$1 name=$2
  say ""
  say "  ${B}${MG}NODE FIX${R} ${D}→ ${name} (#${id})${R}"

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

  local port base ssl_enabled cert
  port=$(awk '/^[[:space:]]*port:/{print $2; exit}' "$CONFIG_DIR/config.yml")
  base=$(awk '/^[[:space:]]*data:/{print $2; exit}' "$CONFIG_DIR/config.yml")
  ssl_enabled=$(awk '/^[[:space:]]*enabled:/{print $2; exit}' "$CONFIG_DIR/config.yml")
  cert=$(awk '/^[[:space:]]*cert:/{print $2; exit}' "$CONFIG_DIR/config.yml")
  if [[ -n "$port" ]]; then ok "wings will answer on port ${port}"; fi
  if [[ -n "$base" ]]; then
    mkdir -p "${base}/volumes" "${base}/archives"
    ok "Data dir ready: ${base}"
  fi
  if [[ "$ssl_enabled" == "true" && -n "$cert" && ! -f "$cert" ]]; then
    warn "Certificate missing: ${cert}"
    warn "wings will refuse to start. Use the tunnel/proxy option, or issue a cert with certbot."
  fi

  spin "Repairing Docker (restart + wait until ready)" bash -c '
    systemctl enable --now docker >/dev/null 2>&1
    systemctl restart docker
    for i in $(seq 1 30); do docker info >/dev/null 2>&1 && exit 0; sleep 1; done
    exit 1' || die "Docker did not come back up."

  spin "Verifying the Wings binary" bash -c "install -d /var/run/wings && '$WINGS_BIN' --version" \
    || die "Wings binary is missing or broken."

  systemctl daemon-reload
  systemctl reset-failed wings >/dev/null 2>&1 || true
  spin "Restarting wings" systemctl restart wings || {
    say ""; say "  ${D}Last 25 log lines:${R}"
    journalctl -u wings -n 25 --no-pager 2>/dev/null | sed 's/^/     /' || true
    die "wings failed to start."
  }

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
final_panel=$(ask "Panel FQDN" "$panel_input")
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
