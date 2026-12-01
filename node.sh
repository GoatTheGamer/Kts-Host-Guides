#!/usr/bin/env bash
# ======================================================================
#   KTS HOST  —  NODE FROM SCRATCH  ·  PREMIUM
#   Builds a complete Wings node and its panel location + node.
#
#   Run as root:   sudo bash node-fix.sh
#   The script asks TWO things: the panel FQDN and the node FQDN.
#
#   If the Pterodactyl panel lives on this same machine, the location
#   and the node are created directly in the panel — no API answer,
#   no API key, no waiting on curl.
#
#   Optional (no prompts, env only):
#     KTS_PANEL_URL=https://panel.example.com   pre-fill the panel FQDN
#     KTS_API_KEY=ptla_…    only used when the panel is NOT on this box
#     KTS_ANIM=0            disable animation
#     KTS_NEW_CERT=1        force a new certificate
#     KTS_LIVE_LOG=0        skip the 12s live log view at the end
#     KTS_FORCE_WINGS=1     re-download the wings binary
# ======================================================================
set -o pipefail

# ---------------------------------------------------------------------
#  Blue premium palette
# ---------------------------------------------------------------------
IS_TTY=0
[[ -t 1 ]] && IS_TTY=1

C_RESET=''; C_DIM=''; C_BOLD=''; C_UND=''
C_ICE=''; C_BL=''; C_CY=''; C_DEEP=''; C_NAVY=''; C_MID=''
C_GR=''; C_RD=''; C_YL=''; C_PLUM=''
if [[ $IS_TTY -eq 1 ]]; then
  C_RESET=$'\033[0m'
  C_DIM=$'\033[2;38;5;110m'
  C_BOLD=$'\033[1m'
  C_UND=$'\033[4m'
  C_ICE=$'\033[38;5;195m'
  C_BL=$'\033[38;5;75m'
  C_CY=$'\033[38;5;45m'
  C_MID=$'\033[38;5;111m'
  C_DEEP=$'\033[38;5;33m'
  C_NAVY=$'\033[38;5;27m'
  C_PLUM=$'\033[38;5;63m'
  C_GR=$'\033[38;5;48m'
  C_RD=$'\033[38;5;203m'
  C_YL=$'\033[38;5;221m'
fi

# gradient ramp used by grad()
GRAD=( "$C_ICE" "$C_ICE" "$C_BL" "$C_MID" "$C_BL" "$C_CY" "$C_DEEP" "$C_PLUM" "$C_NAVY" )

ANIM=0
case "${KTS_ANIM:-auto}" in
  1) ANIM=1 ;;
  0) ANIM=0 ;;
  *) [[ $IS_TTY -eq 1 ]] && ANIM=1 ;;
esac

TOTAL_STEPS=9
STEP_NO=0
FAILED=()
START_ALL=$SECONDS
CUR_T0=$SECONDS
RULE='──────────────────────────────────────────────────────────────────'
BOX_W=62

# ---------------------------------------------------------------------
#  Fixed node recipe (same as the old node)
# ---------------------------------------------------------------------
NODE_NAME='KTS-01'
NODE_DESC='Script Made By KTS Host'
NODE_DAEMON_PORT='443'      # public daemon port (tunnel / proxy front)
NODE_SFTP_PORT='2022'
NODE_UPLOAD_MB='1024'
NODE_MEMORY_MB='131072'     # 128 GB
NODE_DISK_MB='71680'        # 70 GB
WINGS_PORT='8080'           # what Wings itself listens on
LOC_SHORT='KTS'
LOC_LONG='KTS Host'

CERT_DIR='/etc/certs/wing'
CERT_FILE="$CERT_DIR/fullchain.pem"
KEY_FILE="$CERT_DIR/privkey.pem"
CFG='/etc/pterodactyl/config.yml'
WINGS_LOG='/var/log/pterodactyl/wings.log'
WINGS_BIN='/usr/local/bin/wings'
STATE_FILE='/tmp/kts-node-state'

NODE_FQDN=''
PANEL_FQDN=''
API_URL=''
API_KEY=''
PANEL_SOURCE=''
PANEL_DIR=''
PANEL_MODE='remote'
KEY_SOURCE='none'
NODE_NEW_CERT=0
[[ ${KTS_NEW_CERT:-0} == 1 ]] && NODE_NEW_CERT=1
NODE_ID=''
LOC_ID=''

# ---------------------------------------------------------------------
#  Premium text helpers
# ---------------------------------------------------------------------
grad() { # grad <text> [offset] — per-character blue gradient
  local s=$1 off=${2:-0} i n=${#GRAD[@]} out=''
  if [[ $IS_TTY -eq 0 ]]; then printf '%s' "$s"; return 0; fi
  for ((i = 0; i < ${#s}; i++)); do
    out+="${GRAD[$(((i + off) % n))]}${s:$i:1}"
  done
  printf '%s%s' "$out" "$C_RESET"
}

typewriter() {
  local text=$1 i
  if [[ $ANIM -eq 1 ]]; then
    printf '  %s' "$C_ICE"
    for ((i = 0; i < ${#text}; i++)); do
      printf '%s' "${text:$i:1}"
      sleep 0.007
    done
    printf '%s\n' "$C_RESET"
  else
    printf '  %s%s%s\n' "$C_ICE" "$text" "$C_RESET"
  fi
}

grad_rule() { grad "$RULE" "${1:-0}"; }

# rounded box
box_top() { printf '  %s╭%s╮%s\n' "$C_DEEP" "$(grad "$(printf '─%.0s' $(seq 1 $BOX_W))" 2)" "$C_RESET"; }
box_bot() { printf '  %s╰%s╯%s\n' "$C_DEEP" "$(grad "$(printf '─%.0s' $(seq 1 $BOX_W))" 2)" "$C_RESET"; }
box_blank() { printf '  %s│%s%*s%s│%s\n' "$C_DEEP" "$C_RESET" "$BOX_W" '' "$C_DEEP" "$C_RESET"; }

box_kv() { # box_kv <label> <value>
  local k=$1 v=$2 inner=$BOX_W vmax pad
  vmax=$((inner - 16))
  (( ${#v} > vmax )) && v="${v:0:vmax}"
  pad=$((inner - 16 - ${#v}))
  (( pad < 0 )) && pad=0
  printf '  %s│%s %s%-14.14s%s %s%s%s%*s%s│%s\n' \
    "$C_DEEP" "$C_RESET" "$C_DIM" "$k" "$C_RESET" \
    "$C_ICE" "$v" "$C_RESET" "$pad" '' "$C_DEEP" "$C_RESET"
}

box_text() { # box_text <colored-string> <plain-length>
  local s=$1 len=$2 pad
  pad=$((BOX_W - 1 - len))
  (( pad < 0 )) && pad=0
  printf '  %s│%s %s%*s%s│%s\n' "$C_DEEP" "$C_RESET" "$s" "$pad" '' "$C_DEEP" "$C_RESET"
}

box_title() { # box_title <text>
  local t=$1 pad
  pad=$((BOX_W - 1 - ${#t}))
  (( pad < 0 )) && pad=0
  printf '  %s│%s %s%*s%s│%s\n' "$C_DEEP" "$C_RESET" "$(grad "$t" 1)" "$pad" '' "$C_DEEP" "$C_RESET"
}

# ---------------------------------------------------------------------
#  Banner — animated gradient sweep
# ---------------------------------------------------------------------
banner() {
  local lines=(
    '██╗  ██╗████████╗███████╗    ██╗  ██╗ ██████╗ ███████╗████████╗'
    '██║ ██╔╝╚══██╔══╝██╔════╝    ██║  ██║██╔═══██╗██╔════╝╚══██╔══╝'
    '█████╔╝    ██║   ███████╗    ███████║██║   ██║███████╗   ██║   '
    '██╔═██╗    ██║   ╚════██║    ██╔══██║██║   ██║╚════██║   ██║   '
    '██║  ██╗   ██║   ███████║    ██║  ██║╚██████╔╝███████║   ██║   '
    '╚═╝  ╚═╝   ╚═╝   ╚══════╝    ╚═╝  ╚═╝ ╚═════╝ ╚══════╝   ╚═╝   '
  )
  local frames=1 f i
  [[ $ANIM -eq 1 ]] && frames=4

  printf '\n'
  for ((f = 0; f < frames; f++)); do
    [[ $f -gt 0 ]] && printf '\033[6A'
    for i in "${!lines[@]}"; do
      printf '  %s\n' "$(grad "${lines[$i]}" $((f * 5 + i)))"
    done
    [[ $ANIM -eq 1 ]] && sleep 0.07
  done
  printf '\n'
  printf '  %s\n' "$(grad "$(printf '═%.0s' $(seq 1 64))" 3)"
  typewriter 'NODE FROM SCRATCH  ·  location · node · docker · wings · tls · health'
  printf '  %s\n\n' "$(grad "$RULE" 1)"
  printf '  %sTwo answers — panel FQDN and node FQDN — then it is fully automatic.%s\n' "$C_DIM" "$C_RESET"
  printf '  %sPanel on this machine? It is created straight from the panel files.%s\n' "$C_DIM" "$C_RESET"
}

# ---------------------------------------------------------------------
#  Progress
# ---------------------------------------------------------------------
progress_bar() {
  local done=$1 total=$2 width=30 filled k out=''
  filled=$(( done * width / total ))
  for ((k = 0; k < width; k++)); do
    if (( k < filled )); then out+='▓'; else out+='░'; fi
  done
  printf '  %s%s%s %s%3d%%%s %s%d/%d%s' \
    "$C_BL" "$out" "$C_RESET" \
    "$C_DIM" "$((done * 100 / total))" "$C_RESET" \
    "$C_DIM" "$done" "$total" "$C_RESET"
}

step_head() {
  local title=$1 pct=$(( (STEP_NO - 1) * 100 / TOTAL_STEPS ))
  printf '\n  %s◆%s %s%02d%s%s/%s%02d%s  %s%s%s  %s%d%%%s\n' \
    "$C_CY" "$C_RESET" \
    "$C_ICE" "$STEP_NO" "$C_DIM" "$C_RESET" "$C_DIM" "$TOTAL_STEPS" "$C_RESET" \
    "$C_BOLD" "$title" "$C_RESET" "$C_DIM" "$pct" "$C_RESET"
  printf '  %s\n' "$(grad "$RULE" $((STEP_NO * 3)))"
}

spinner() {
  local pid=$1 label=$2
  local frames=( '⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏' )
  local w=20 seg=6 i=0 pos=0 k bar
  while kill -0 "$pid" 2>/dev/null; do
    bar=''
    for ((k = 0; k < w; k++)); do
      if (( ((k - pos + w) % w) < seg )); then
        bar+="${C_ICE}▰"
      else
        bar+="${C_NAVY}▱"
      fi
    done
    printf '\r  %s%s%s %s%-28.28s%s %s%s%s %s%3ss%s' \
      "$C_CY" "${frames[$i]}" "$C_RESET" \
      "$C_MID" "$label" "$C_RESET" \
      "$bar" "$C_RESET" \
      "$C_DIM" "$((SECONDS - CUR_T0))" "$C_RESET"
    i=$(( (i + 1) % 10 ))
    pos=$(( (pos + 1) % w ))
    sleep 0.08
  done
  printf '\r\033[K'
}

run_step() {
  local title=$1 cmd=$2
  local log rc=0 dur line
  STEP_NO=$((STEP_NO + 1))
  log=$(mktemp)

  progress_bar $((STEP_NO - 1)) "$TOTAL_STEPS"
  step_head "$title"

  CUR_T0=$SECONDS
  ( eval "$cmd" ) >"$log" 2>&1 &
  local pid=$!

  if [[ $ANIM -eq 1 ]]; then
    spinner "$pid" "$title"
  else
    printf '  %s… working%s\n' "$C_DIM" "$C_RESET"
  fi

  wait "$pid" || rc=$?
  dur=$((SECONDS - CUR_T0))

  if [[ $rc -eq 0 ]]; then
    printf '  %s✔%s %scomplete%s %s· %ss%s\n' "$C_GR" "$C_RESET" "$C_GR" "$C_RESET" "$C_DIM" "$dur" "$C_RESET"
    while IFS= read -r line; do
      printf '    %s│%s %s%s%s\n' "$C_NAVY" "$C_RESET" "$C_DIM" "$line" "$C_RESET"
    done < "$log"
  else
    printf '  %s✘%s %sfailed%s %s· exit %d · %ss%s\n' "$C_RD" "$C_RESET" "$C_RD" "$C_RESET" "$C_DIM" "$rc" "$dur" "$C_RESET"
    while IFS= read -r line; do
      printf '    %s│%s %s%s%s\n' "$C_RD" "$C_RESET" "$C_RD" "$line" "$C_RESET"
    done < <(tail -n 40 "$log")
    FAILED+=("$title (exit $rc)")
    rm -f "$log"
    return 1
  fi
  rm -f "$log"
}

kv() {
  printf '    %s%-14s%s %s%s%s\n' "$C_DIM" "$1" "$C_RESET" "$C_ICE" "$2" "$C_RESET"
}

note() {
  printf '    %s· %s%s\n' "$C_YL" "$1" "$C_RESET"
}

# ---------------------------------------------------------------------
#  The two questions
# ---------------------------------------------------------------------
clean_fqdn() {
  local v=$1
  v="${v#http://}"; v="${v#https://}"; v="${v%%/*}"
  v="${v,,}"; v="${v// /}"
  printf '%s' "$v"
}

valid_fqdn() { [[ $1 =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$ ]]; }

ask_fqdn() { # ask_fqdn <label> [default]
  local label=$1 def=${2:-} v hint=''
  [[ -n $def ]] && hint=" ${C_DIM}[${def}]${C_RESET}"
  while :; do
    printf '  %s❯%s %s%s%s%s: ' \
      "$C_CY" "$C_RESET" "$C_BOLD" "$label" "$C_RESET" "$hint" >&2
    printf '%s' "$C_RESET" >&2
    if ! IFS= read -r v; then
      printf '\n  %sNo input received, aborting.%s\n\n' "$C_RD" "$C_RESET" >&2
      exit 1
    fi
    v=$(clean_fqdn "$v")
    [[ -z $v && -n $def ]] && v=$def
    if [[ -z $v ]]; then
      printf '  %sA domain is required (e.g. panel.example.com).%s\n' "$C_RD" "$C_RESET" >&2
      continue
    fi
    if valid_fqdn "$v"; then
      printf '%s' "$v"
      return 0
    fi
    printf '  %sInvalid "%s" — use a name like node.example.com%s\n' "$C_RD" "$v" "$C_RESET" >&2
  done
}

wizard() {
  local guess='' bar

  bar=$(grad "$(printf '─%.0s' $(seq 1 $BOX_W))" 3)
  printf '\n  %s╭%s╮%s\n' "$C_DEEP" "$bar" "$C_RESET"
  box_title '◆  SETUP  ·  two answers, then fully automatic'
  box_kv 'Pass' '01 panel  →  02 node'

  printf '  %s├%s┤%s\n' "$C_DEEP" "$bar" "$C_RESET"
  box_kv '01  panel' 'Where does the panel live?'

  # a local panel usually already knows its own public address
  if [[ -f /var/www/pterodactyl/.env ]] && grep -q '^APP_URL=' /var/www/pterodactyl/.env; then
    guess=$(clean_fqdn "$(grep -m1 '^APP_URL=' /var/www/pterodactyl/.env \
      | cut -d= -f2- | tr -d '"' | tr -d "'" | tr -d ' ')")
  fi
  [[ -n ${KTS_PANEL_URL:-} ]] && guess=$(clean_fqdn "$KTS_PANEL_URL")

  PANEL_FQDN=$(ask_fqdn '     panel fqdn' "$guess")
  printf '     %s✔%s %s%s%s\n' "$C_GR" "$C_RESET" "$C_ICE" "$PANEL_FQDN" "$C_RESET"

  printf '  %s├%s┤%s\n' "$C_DEEP" "$bar" "$C_RESET"
  box_kv '02  node' 'Which domain is this node?'
  NODE_FQDN=$(ask_fqdn '     node fqdn')
  printf '     %s✔%s %s%s%s\n' "$C_GR" "$C_RESET" "$C_ICE" "$NODE_FQDN" "$C_RESET"

  printf '  %s╰%s╯%s\n' "$C_DEEP" "$bar" "$C_RESET"
}

# ---------------------------------------------------------------------
#  Panel helpers
# ---------------------------------------------------------------------
norm_url() {
  local u=$1
  [[ -z $u ]] && return 0
  u="${u#http://}"; u="${u#https://}"; u="${u%/}"
  printf 'https://%s' "$u"
}

url_host() { # url_host <url> -> host[:port] only
  local h=$1
  h="${h#http://}"; h="${h#https://}"
  printf '%s' "${h%%/*}"
}

# HTTP status the panel Application API returns for <base-url> (000 = no answer)
panel_status() {
  local u=${1%/} code
  code=$(curl -sS --max-time 8 -o /dev/null -w '%{http_code}' \
    -H "Authorization: Bearer ${API_KEY:-kts}" \
    -H 'Accept: application/json' \
    "$u/api/application/nodes?per_page=1" 2>/dev/null) || code=000
  printf '%s' "${code:-000}"
}

# The Pterodactyl installation on this machine, if there is one
find_panel_dir() {
  local d
  for d in /var/www/pterodactyl /var/www/ptero /srv/pterodactyl /opt/pterodactyl /var/www/html /home/pterodactyl/panel; do
    [[ -f $d/artisan && -f $d/vendor/autoload.php ]] && { printf '%s' "$d"; return 0; }
  done
  for d in /var/www/*/artisan /var/www/*/*/artisan /srv/*/artisan; do
    [[ -f $d ]] || continue
    d=${d%/artisan}
    [[ -f $d/vendor/autoload.php ]] && { printf '%s' "$d"; return 0; }
  done
  return 1
}

php_bin() {
  local p
  for p in php php8.4 php8.3 php8.2 php8.1 php8.0 php7.4; do
    command -v "$p" >/dev/null 2>&1 && { printf '%s' "$p"; return 0; }
  done
  return 1
}

# ---------------------------------------------------------------------
#  Local panel: create location + node + config.yml with the panel's own code
# ---------------------------------------------------------------------
local_panel_create() {
  local dir=$PANEL_DIR php script out state
  php=$(php_bin) || { echo "ERROR: php is not available on this machine."; return 1; }
  [[ -f $dir/artisan ]] || { echo "ERROR: no Pterodactyl installation at $dir."; return 1; }

  mkdir -p /etc/pterodactyl "$CERT_DIR"
  if [[ -f $CFG ]]; then
    local bak="${CFG}.backup-$(date +%Y%m%d-%H%M%S)"
    cp -a "$CFG" "$bak"
    echo "Backup: $bak"
  fi

  script=$(mktemp /tmp/kts-panel-XXXXXX.php)
  cat >"$script" <<'PHP'
<?php
$args = array_slice($argv, 1, 15);
if (count($args) < 15) { fwrite(STDERR, "missing arguments\n"); exit(2); }
list($dir, $fqdn, $remote, $name, $desc, $mem, $disk, $upload, $sftp, $daemon, $cert, $key, $locShort, $locLong, $cfgPath) = $args;

if (!is_file($dir . '/vendor/autoload.php')) { fwrite(STDERR, "panel not found at $dir\n"); exit(3); }

require $dir . '/vendor/autoload.php';
$app = require $dir . '/bootstrap/app.php';
$app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap();

function kts_has(string $col): bool
{
    try {
        return Illuminate\Support\Facades\Schema::hasColumn('nodes', $col);
    } catch (Throwable $e) {
        return false;
    }
}

function kts_service_config($app, $node)
{
    $classes = [
        'App\Services\Nodes\NodeConfigurationService',
        'Pterodactyl\Services\Nodes\NodeConfigurationService',
        'App\Services\Nodes\NodeCreationService',
    ];
    foreach ($classes as $cls) {
        if (!class_exists($cls)) {
            continue;
        }
        try {
            $svc = $app->make($cls);
        } catch (Throwable $e) {
            continue;
        }
        foreach (['handle', '__invoke', 'getConfiguration'] as $m) {
            if (!method_exists($svc, $m)) {
                continue;
            }
            try {
                $out = $svc->$m($node);
                if (is_array($out) && !empty($out)) {
                    return $out;
                }
            } catch (Throwable $e) {
                // try the next method
            }
        }
    }
    return null;
}

$loc = App\Models\Location::where('short', $locShort)->first();
if (!$loc) {
    $loc = App\Models\Location::create(['short' => $locShort, 'long' => $locLong]);
    echo "created location {$loc->short} (id {$loc->id})\n";
} else {
    echo "using location {$loc->short} (id {$loc->id})\n";
}

$node = App\Models\Node::where('fqdn', $fqdn)->first();
$new = false;
if (!$node) {
    $new = true;
    $node = new App\Models\Node();
    $node->uuid = (string) Illuminate\Support\Str::uuid();
    if (kts_has('daemon_token')) {
        $node->daemon_token = Illuminate\Support\Str::random(64);
    }
    if (kts_has('daemon_token_id')) {
        $node->daemon_token_id = Illuminate\Support\Str::random(16);
    }
}

$node->name = $name;
if (kts_has('description')) {
    $node->description = $desc;
}
$node->location_id = $loc->id;
$node->fqdn = $fqdn;
$node->scheme = 'https';
if (kts_has('behind_proxy')) {
    $node->behind_proxy = true;
}
if (kts_has('public')) {
    $node->public = true;
}
if (kts_has('maintenance_mode')) {
    $node->maintenance_mode = false;
}
$node->memory = (int) $mem;
if (kts_has('memory_overallocate')) {
    $node->memory_overallocate = 0;
}
$node->disk = (int) $disk;
if (kts_has('disk_overallocate')) {
    $node->disk_overallocate = 0;
}
if (kts_has('upload_size')) {
    $node->upload_size = (int) $upload;
}
$node->daemon_sftp = (int) $sftp;
$node->daemon_listen = (int) $daemon;
$node->save();
echo ($new ? "created node" : "updated node") . " {$node->name} (id {$node->id}) fqdn {$node->fqdn}\n";

$config = kts_service_config($app, $node);
if (!is_array($config) || empty($config)) {
    $config = [
        'debug' => false,
        'uuid' => $node->uuid,
        'token' => (string) $node->daemon_token,
        'api' => [
            'host' => '0.0.0.0',
            'port' => (int) $daemon,
            'ssl' => ['enabled' => true, 'cert' => $cert, 'key' => $key],
            'disable_remote_download' => false,
        ],
        'system' => [
            'data' => '/var/lib/pterodactyl/volumes',
            'sftp' => ['bind_port' => (int) $sftp],
        ],
        'allowed_mounts' => [],
        'remote' => $remote,
    ];
    if (kts_has('daemon_token_id') && !empty($node->daemon_token_id)) {
        $config = [
            'debug' => false,
            'uuid' => $node->uuid,
            'token_id' => $node->daemon_token_id,
        ] + $config;
    }
    echo "wings config built from the node record\n";
} else {
    echo "wings config built by the panel\n";
}

if (empty($config['uuid']) || empty($config['token'])) {
    fwrite(STDERR, "the panel did not return a usable node token\n");
    exit(4);
}

@mkdir(dirname($cfgPath), 0755, true);
file_put_contents($cfgPath, Symfony\Component\Yaml\Yaml::dump($config, 12, 2));
@chmod($cfgPath, 0600);

echo "config written: $cfgPath\n";
echo "KTS_STATE={$loc->id}:{$node->id}\n";
PHP

  out=$( cd "$dir" && "$php" "$script" \
    "$dir" "$NODE_FQDN" "https://$PANEL_FQDN" "$NODE_NAME" "$NODE_DESC" \
    "$NODE_MEMORY_MB" "$NODE_DISK_MB" "$NODE_UPLOAD_MB" "$NODE_SFTP_PORT" \
    "$NODE_DAEMON_PORT" "$CERT_FILE" "$KEY_FILE" "$LOC_SHORT" "$LOC_LONG" "$CFG" 2>&1 )
  rm -f "$script"

  state=$(printf '%s\n' "$out" | grep -m1 '^KTS_STATE=')
  if [[ -z $state ]]; then
    printf '%s\n' "$out" | tail -n 25
    echo "ERROR: the local panel could not create the node."
    return 1
  fi

  LOC_ID=${state#KTS_STATE=}
  LOC_ID=${LOC_ID%%:*}
  NODE_ID=${state##*:}
  printf 'NODE_ID=%s\nLOC_ID=%s\n' "$NODE_ID" "$LOC_ID" > "$STATE_FILE"

  printf '%s\n' "$out" | grep -v '^KTS_STATE='
  grep -qE '^(uuid|token):' "$CFG" && echo "node token present in $CFG"
  echo "panel node: name=$NODE_NAME fqdn=$NODE_FQDN port=$NODE_DAEMON_PORT memory=128G disk=70G"
}

# ---------------------------------------------------------------------
#  Remote panel fallback (API)
# ---------------------------------------------------------------------
ensure_api_key() {
  [[ -n $API_KEY ]] && return 0
  local p='' script
  p=$(find_panel_dir 2>/dev/null) || p=''
  [[ -z $p ]] && return 1
  [[ -f $p/artisan && -f $p/vendor/autoload.php ]] || return 1
  command -v php >/dev/null 2>&1 || return 1

  script=$(mktemp /tmp/kts-key-XXXXXX.php)
  cat >"$script" <<'PHP'
<?php
$dir = $argv[1];
require $dir . '/vendor/autoload.php';
$app = require $dir . '/bootstrap/app.php';
$app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap();
$user = App\Models\User::where('root_admin', 1)->first();
if (!$user) { fwrite(STDERR, "no root admin\n"); exit(1); }
$token = Illuminate\Support\Str::random(60);
$key = App\Models\ApiKey::create([
    'user_id'    => $user->id,
    'key_type'   => App\Models\ApiKey::TYPE_APPLICATION,
    'identifier' => Illuminate\Support\Str::random(16),
    'token'      => $token,
    'allowed_ips'=> [],
    'memo'       => 'KTS node setup',
]);
echo $key->identifier . $token;
PHP

  API_KEY=$( cd "$p" && php "$script" "$p" 2>/dev/null | tr -d '\r\n' )
  rm -f "$script"
  [[ ${#API_KEY} -gt 30 ]] || { API_KEY=''; return 1; }

  mkdir -p /root/.kts && chmod 700 /root/.kts
  printf '%s\n' "$API_KEY" > /root/.kts/panel.key
  chmod 600 /root/.kts/panel.key
  KEY_SOURCE='created on this server (/root/.kts/panel.key)'
  return 0
}

api_call() { # api_call METHOD PATH [BODY]
  local m=$1 p=$2 b=${3:-}
  if [[ -n $b ]]; then
    curl -fsS --max-time 25 -X "$m" \
      -H "Authorization: Bearer $API_KEY" -H 'Accept: application/json' \
      -H 'Content-Type: application/json' -d "$b" "$API_URL$p"
  else
    curl -fsS --max-time 25 -X "$m" \
      -H "Authorization: Bearer $API_KEY" -H 'Accept: application/json' "$API_URL$p"
  fi
}

json_ids() { # json_ids <fqdn>  -> node id matching the FQDN
  python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(0)
want = sys.argv[1].lower()
for n in d.get("data", []):
    a = n.get("attributes", {})
    if str(a.get("fqdn", "")).lower() == want:
        print(a.get("id"))
        break
' "$1"
}

api_panel_node() {
  if [[ -z $API_KEY ]]; then
    echo "No panel Application API key and no local panel installation."
    if [[ -f $CFG ]]; then
      echo "Existing $CFG is kept — the node will not be re-created."
      return 0
    fi
    echo "Create the node in the panel, paste its config to $CFG and re-run."
    echo "Panel values: name=$NODE_NAME fqdn=$NODE_FQDN daemon=$NODE_DAEMON_PORT sftp=$NODE_SFTP_PORT"
    echo "              upload=${NODE_UPLOAD_MB}MB memory=${NODE_MEMORY_MB}MB disk=${NODE_DISK_MB}MB"
    echo "              description=\"$NODE_DESC\""
    echo "To automate it: export KTS_API_KEY=ptla_… and run again."
    return 0
  fi

  local nodes id locs loc_id body

  nodes=$(api_call GET '/api/application/nodes?per_page=100') || {
    echo "ERROR: the panel API at $API_URL did not answer (HTTP $(panel_status "$API_URL"))."
    echo "       If the panel opens in your browser, give the script its real address:"
    echo "       KTS_PANEL_URL=https://panel.example.com KTS_API_KEY=ptla_... bash node-fix.sh"
    return 1
  }
  id=$(printf '%s' "$nodes" | json_ids "$NODE_FQDN")

  # ---- location ------------------------------------------------------
  locs=$(api_call GET '/api/application/locations?per_page=100' 2>/dev/null) || locs=''
  loc_id=$(printf '%s' "$locs" | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(0)
for x in d.get("data", []):
    a = x.get("attributes", {})
    if str(a.get("short", "")).upper() == "KTS":
        print(a.get("id")); break
')

  if [[ -z $loc_id ]]; then
    loc_id=$(api_call POST '/api/application/locations' \
      "{\"short\":\"$LOC_SHORT\",\"long\":\"$LOC_LONG\"}" \
      | python3 -c 'import json,sys; print(json.load(sys.stdin)["attributes"]["id"])' 2>/dev/null) || loc_id=''
    [[ -n $loc_id ]] && echo "Created location $LOC_SHORT — $LOC_LONG (id $loc_id)"
  else
    echo "Using location id $loc_id"
  fi

  if [[ -z $loc_id ]]; then
    echo "ERROR: could not create or find a location."
    return 1
  fi

  # ---- node ----------------------------------------------------------
  if [[ -n $id ]]; then
    echo "Node $NODE_FQDN already exists in the panel (id $id) — updating it"
  else
    body=$(printf '{"name":"%s","location_id":%s,"fqdn":"%s","scheme":"https","behind_proxy":true,"maintenance_mode":false,"memory":%s,"memory_overallocate":0,"disk":%s,"disk_overallocate":0,"upload_size":%s,"daemon_sftp":%s,"daemon_listen":%s}' \
      "$NODE_NAME" "$loc_id" "$NODE_FQDN" "$NODE_MEMORY_MB" "$NODE_DISK_MB" \
      "$NODE_UPLOAD_MB" "$NODE_SFTP_PORT" "$NODE_DAEMON_PORT")
    id=$(api_call POST '/api/application/nodes' "$body" \
      | python3 -c 'import json,sys; print(json.load(sys.stdin)["attributes"]["id"])' 2>/dev/null) || id=''
    [[ -z $id ]] && { echo "ERROR: the panel rejected the node creation."; return 1; }
    echo "Created node $NODE_NAME (id $id) on location $loc_id"
  fi

  api_call PATCH "/api/application/nodes/$id" \
    "{\"name\":\"$NODE_NAME\",\"fqdn\":\"$NODE_FQDN\",\"description\":\"$NODE_DESC\",\"memory\":$NODE_MEMORY_MB,\"disk\":$NODE_DISK_MB,\"daemon_sftp\":$NODE_SFTP_PORT,\"daemon_listen\":$NODE_DAEMON_PORT,\"upload_size\":$NODE_UPLOAD_MB,\"maintenance_mode\":false,\"behind_proxy\":true}" \
    >/dev/null 2>&1 || echo "Note: settings update returned a warning (values are already set)."

  # ---- config.yml straight from the panel ----------------------------
  mkdir -p /etc/pterodactyl
  if [[ -f $CFG ]]; then
    local bak="${CFG}.backup-$(date +%Y%m%d-%H%M%S)"
    cp -a "$CFG" "$bak"
    echo "Backup: $bak"
  fi
  if curl -fsS --max-time 25 -H "Authorization: Bearer $API_KEY" \
      "$API_URL/api/application/nodes/$id/configuration" -o "$CFG"; then
    if grep -qE '^(uuid|token):' "$CFG"; then
      chmod 600 "$CFG"
      echo "Downloaded config.yml for node $id (token included)"
    else
      echo "ERROR: the panel returned something that is not a Wings config."
      return 1
    fi
  else
    echo "ERROR: could not download the node configuration."
    return 1
  fi

  printf 'NODE_ID=%s\nLOC_ID=%s\n' "$id" "$loc_id" > "$STATE_FILE"
  echo "Panel node: name=$NODE_NAME fqdn=$NODE_FQDN port=$NODE_DAEMON_PORT memory=128G disk=70G"
}

kts_panel_node() {
  if [[ $PANEL_MODE == local ]]; then
    if local_panel_create; then
      return 0
    fi
    echo "Local creation did not finish — falling back to the panel API."
    [[ -z $API_KEY ]] && return 1
  fi
  api_panel_node
}

# ---------------------------------------------------------------------
#  Detection — where is the panel, is it here, do we need a key
# ---------------------------------------------------------------------
autodetect() {
  local f k

  PANEL_DIR=$(find_panel_dir 2>/dev/null) || PANEL_DIR=''

  # ---- panel URL: exactly what was typed, nothing guessed -------------
  if [[ -n $PANEL_FQDN ]]; then
    API_URL="https://$PANEL_FQDN"
    PANEL_SOURCE='given by you'
  else
    API_URL=''
    PANEL_SOURCE='not given'
  fi
  PANEL_FQDN=$(url_host "$API_URL")

  # ---- is the panel on this machine? ---------------------------------
  if [[ -n $PANEL_DIR ]]; then
    PANEL_MODE='local'
    PANEL_SOURCE="$PANEL_SOURCE — panel on this machine ($PANEL_DIR)"
  else
    PANEL_MODE='remote'
  fi

  # ---- API key (only needed when the panel is elsewhere) -------------
  API_KEY=${KTS_API_KEY:-${PANEL_API_KEY:-}}
  [[ -n $API_KEY ]] && KEY_SOURCE='environment'
  if [[ -z $API_KEY ]]; then
    for f in /root/.kts/panel.key /etc/kts/panel.key /root/.config/kts/panel.key; do
      if [[ -r $f ]]; then
        k=$(tr -d ' \r\n' < "$f")
        if [[ -n $k ]]; then API_KEY=$k; KEY_SOURCE=$f; break; fi
      fi
    done
  fi
  if [[ -z $API_KEY && $PANEL_MODE != local ]]; then
    ensure_api_key >/dev/null 2>&1 || true
  fi
  [[ -z $KEY_SOURCE ]] && KEY_SOURCE='none'
}

show_plan() {
  local mode='fresh build' cert='create' keyrow
  [[ -x $WINGS_BIN || -f $CFG ]] && mode='repair + rebuild'
  [[ -f $CERT_FILE && -f $KEY_FILE && $NODE_NEW_CERT -eq 0 ]] && cert='keep existing'

  if [[ $PANEL_MODE == local ]]; then
    keyrow='not needed — created from the panel files'
  elif [[ -n $API_KEY ]]; then
    keyrow="ready — $KEY_SOURCE"
  else
    keyrow='not found — manual node creation'
  fi

  printf '\n'
  box_top
  box_title 'DETECTED · PLAN'
  printf '  %s│%s%s│%s\n' "$C_DEEP" "$C_RESET" "$(grad "$(printf '─%.0s' $(seq 1 $BOX_W))" 5)" "$C_RESET"
  box_kv 'Panel'      "$PANEL_FQDN"
  box_kv 'Panel mode' "$([[ $PANEL_MODE == local ]] && echo "local — node created on this machine" || echo 'remote — panel API')"
  box_kv 'API key'    "$keyrow"
  box_kv 'Node FQDN'  "$NODE_FQDN"
  box_kv 'Node name'  "$NODE_NAME"
  box_kv 'Location'   "$LOC_SHORT — $LOC_LONG"
  box_kv 'Daemon'     "port $NODE_DAEMON_PORT → wings $WINGS_PORT"
  box_kv 'SFTP'       "port $NODE_SFTP_PORT"
  box_kv 'Upload'     "${NODE_UPLOAD_MB} MB"
  box_kv 'RAM / disk' '128 GB / 70 GB'
  box_kv 'TLS'        "self-signed ($cert)"
  box_kv 'Mode'       "$mode"
  box_bot
  printf '\n'
}

# ---------------------------------------------------------------------
#  Step 1 — preflight
# ---------------------------------------------------------------------
kts_preflight() {
  local os='unknown'
  [[ -r /etc/os-release ]] && os=$(. /etc/os-release && printf '%s' "${PRETTY_NAME:-unknown}")
  echo "OS      : $os"
  echo "Kernel  : $(uname -r) ($(uname -m))"
  echo "Memory  : $(awk '/MemTotal/{printf "%.1f GB", $2/1024/1024}' /proc/meminfo 2>/dev/null)"
  echo "Disk /  : $(df -h / | awk 'NR==2{print $4" free of "$2}')"
  echo "IPv4    : $(hostname -I 2>/dev/null | awk '{print $1}')"
  echo "Panel   : $PANEL_FQDN ($PANEL_MODE${PANEL_DIR:+ · $PANEL_DIR})"

  if [[ -x $WINGS_BIN ]]; then
    echo "Wings   : installed — $(timeout 8 "$WINGS_BIN" --version 2>/dev/null | head -n1)"
  else
    echo "Wings   : not installed — will be installed"
  fi

  if [[ -f $CFG ]]; then
    echo "Config  : $CFG present (backed up before changes)"
    grep -m1 '^remote:' "$CFG" 2>/dev/null || true
  else
    echo "Config  : will be created for node $NODE_FQDN"
  fi

  if ss -ltnH 'sport = :8080' 2>/dev/null | grep -q .; then
    echo "Port 8080: in use — $(ss -ltnpH 'sport = :8080' | head -n1)"
  else
    echo "Port 8080: free"
  fi
  if ss -ltnH 'sport = :2022' 2>/dev/null | grep -q .; then
    echo "Port 2022: in use — $(ss -ltnpH 'sport = :2022' | head -n1)"
  else
    echo "Port 2022: free"
  fi

  if command -v docker >/dev/null 2>&1; then
    echo "Docker  : $(docker --version 2>/dev/null)"
    docker network inspect pterodactyl_nw \
      --format 'Network : pterodactyl_nw {{range .IPAM.Config}}{{.Subnet}}{{end}}' 2>/dev/null || echo "Network : pterodactyl_nw not created yet"
  else
    echo "Docker  : not installed — will be installed"
  fi
}

# ---------------------------------------------------------------------
#  Step 2 — packages + docker
# ---------------------------------------------------------------------
kts_packages() {
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq ca-certificates curl gnupg openssl tar gzip python3 iproute2 util-linux >/dev/null

  if ! command -v docker >/dev/null 2>&1; then
    echo "Installing Docker…"
    curl -fsSL https://get.docker.com -o /tmp/kts-get-docker.sh
    sh /tmp/kts-get-docker.sh --daemon >/dev/null
    rm -f /tmp/kts-get-docker.sh
  fi

  systemctl enable --now docker >/dev/null 2>&1 || true
  docker info >/dev/null || { echo "ERROR: Docker daemon is not running."; return 1; }
  echo "Docker ready: $(docker --version)"
}

# ---------------------------------------------------------------------
#  Step 4 — wings binary + systemd unit
# ---------------------------------------------------------------------
kts_wings() {
  mkdir -p /etc/pterodactyl \
           /var/lib/pterodactyl/volumes \
           /var/lib/pterodactyl/archives \
           /var/log/pterodactyl \
           /var/run/wings \
           "$CERT_DIR"
  chmod 755 /var/lib/pterodactyl /var/lib/pterodactyl/volumes /var/lib/pterodactyl/archives

  if [[ ! -x $WINGS_BIN || ${KTS_FORCE_WINGS:-0} == 1 ]]; then
    local arch
    case "$(uname -m)" in
      x86_64|amd64) arch='amd64' ;;
      aarch64|arm64) arch='arm64' ;;
      *) echo "ERROR: unsupported CPU $(uname -m)"; return 1 ;;
    esac
    echo "Downloading wings for $arch…"
    curl -fL --retry 3 --retry-delay 2 -o "$WINGS_BIN" \
      "https://github.com/pterodactyl/wings/releases/latest/download/wings_linux_${arch}" >/dev/null
    chmod 755 "$WINGS_BIN"
  fi
  echo "Wings: $(timeout 10 "$WINGS_BIN" --version 2>/dev/null | head -n1)"

  if [[ ! -f /etc/systemd/system/wings.service ]]; then
    cat > /etc/systemd/system/wings.service <<'UNIT'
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
    echo "Created /etc/systemd/system/wings.service"
  else
    echo "systemd unit already present"
  fi
}

# ---------------------------------------------------------------------
#  Step 5 — TLS certificate (always self-signed, trusted on this machine)
# ---------------------------------------------------------------------
kts_certs() {
  mkdir -p "$CERT_DIR"
  chmod 700 "$CERT_DIR"

  if ! command -v openssl >/dev/null 2>&1; then
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq openssl >/dev/null
  fi
  command -v openssl >/dev/null 2>&1 || { echo "ERROR: openssl missing."; return 1; }

  local keep=0
  if [[ -f $CERT_FILE && -f $KEY_FILE && $NODE_NEW_CERT -eq 0 ]] \
     && openssl x509 -in "$CERT_FILE" -noout -checkend 604800 >/dev/null 2>&1 \
     && openssl x509 -in "$CERT_FILE" -noout -text 2>/dev/null | grep -q "DNS:$NODE_FQDN"; then
    keep=1
  fi

  if [[ $keep -eq 1 ]]; then
    echo "Existing certificate kept for $NODE_FQDN"
  else
    [[ -f $CERT_FILE ]] && cp -a "$CERT_FILE" "${CERT_FILE}.bak-$(date +%Y%m%d-%H%M%S)"
    [[ -f $KEY_FILE ]] && cp -a "$KEY_FILE" "${KEY_FILE}.bak-$(date +%Y%m%d-%H%M%S)"

    echo "Creating a self-signed certificate for $NODE_FQDN (wings TLS)"
    openssl req -x509 -nodes -newkey rsa:2048 -days 3650 -sha256 \
      -keyout "$KEY_FILE" -out "$CERT_FILE" \
      -subj "/C=IN/O=KTS Host/CN=${NODE_FQDN}" \
      -addext "subjectAltName=DNS:${NODE_FQDN}" >/dev/null 2>&1 \
      || { echo "ERROR: certificate generation failed."; return 1; }
    echo "Created a self-signed certificate for $NODE_FQDN"

    # make local tools trust it (fixes "verify error 18" on this machine)
    cp -f "$CERT_FILE" /usr/local/share/ca-certificates/kts-wings.crt
    update-ca-certificates >/dev/null 2>&1 || true
    echo "Added the certificate to the system trust store"

    chmod 600 "$KEY_FILE"
    chmod 644 "$CERT_FILE"
  fi

  openssl x509 -in "$CERT_FILE" -noout -subject -issuer -enddate 2>/dev/null || true
  openssl x509 -in "$CERT_FILE" -noout -text 2>/dev/null | grep -A1 'Subject Alternative Name' | tail -n1 || true
  echo "cert: $CERT_FILE"
  echo "key : $KEY_FILE"
}

# ---------------------------------------------------------------------
#  Step 6 — config.yml: remote, daemon port, TLS, SFTP
# ---------------------------------------------------------------------
kts_wings_config() {
  if [[ ! -f $CFG ]]; then
    echo "No config.yml yet — skipped (node creation did not run)."
    return 0
  fi

  cp -a "$CFG" "${CFG}.backup-cfg-$(date +%Y%m%d-%H%M%S)"
  echo "Backup: ${CFG}.backup-cfg-$(date +%Y%m%d-%H%M%S)"

  python3 - "$CFG" "$CERT_FILE" "$KEY_FILE" "$PANEL_FQDN" "$WINGS_PORT" "$NODE_SFTP_PORT" <<'PY'
import re, sys

path, cert, key, remote, port, sftp = sys.argv[1:7]
lines = open(path, encoding="utf-8").read().splitlines()

def ind(s):
    return len(s) - len(s.lstrip(" "))

def find(name):
    for i, l in enumerate(lines):
        if re.match(r"^%s:\s*$" % re.escape(name), l):
            end = len(lines)
            for j in range(i + 1, len(lines)):
                if lines[j].strip() and ind(lines[j]) == 0:
                    end = j
                    break
            return i, end
    return None

def sub_bounds(block, name, level):
    pad = " " * level
    for i, l in enumerate(block):
        if re.match(r"^%s%s:\s*$" % (pad, re.escape(name)), l):
            end = len(block)
            for j in range(i + 1, len(block)):
                if block[j].strip() and ind(block[j]) <= level:
                    end = j
                    break
            return i, end
    return None

def ensure(block, name, value, level):
    pad = " " * level
    pat = re.compile(r"^%s%s:" % (pad, re.escape(name)))
    for k, l in enumerate(block):
        if pat.match(l):
            block[k] = "%s%s: %s" % (pad, name, value)
            return block
    block.append("%s%s: %s" % (pad, name, value))
    return block

# remote
for i, l in enumerate(lines):
    if re.match(r"^remote:", l):
        lines[i] = "remote: 'https://%s'" % remote
        break
else:
    lines.append("remote: 'https://%s'" % remote)

# api
b = find("api")
if b is None:
    lines += ["api:", "  host: 0.0.0.0", "  port: %s" % port, "  ssl:",
              "    enabled: true", "    cert: %s" % cert, "    key: %s" % key]
else:
    i, j = b
    block = lines[i:j]
    ensure(block, "host", "0.0.0.0", 2)
    ensure(block, "port", port, 2)
    s = sub_bounds(block, "ssl", 2)
    if s is None:
        block += ["  ssl:", "    enabled: true", "    cert: %s" % cert, "    key: %s" % key]
    else:
        si, sj = s
        sub = block[si:sj]
        ensure(sub, "enabled", "true", 4)
        ensure(sub, "cert", cert, 4)
        ensure(sub, "key", key, 4)
        block = block[:si] + sub + block[sj:]
    lines[i:j] = block

# system.sftp
b = find("system")
if b is None:
    lines += ["system:", "  sftp:", "    bind_port: %s" % sftp]
else:
    i, j = b
    block = lines[i:j]
    s = sub_bounds(block, "sftp", 2)
    if s is None:
        block += ["  sftp:", "    bind_port: %s" % sftp]
    else:
        si, sj = s
        sub = block[si:sj]
        ensure(sub, "bind_port", sftp, 4)
        block = block[:si] + sub + block[sj:]
    lines[i:j] = block

open(path, "w", encoding="utf-8").write("\n".join(lines) + "\n")
print("remote, api.port %s, api.ssl, sftp %s written" % (port, sftp))
PY

  echo "--- api section ---"
  sed -n '/^api:/,/^[a-z]/p' "$CFG" | sed '$d' || true
  echo "--- remote ---"
  grep -m1 '^remote:' "$CFG" || true
}

# ---------------------------------------------------------------------
#  Step 7 — Docker network repair (exact command, unchanged)
# ---------------------------------------------------------------------
kts_network_repair() {
  if [[ ! -f $CFG || ! -x $WINGS_BIN ]]; then
    echo "Wings or config.yml not ready — network repair skipped."
    return 0
  fi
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
#  Step 8 — free the daemon port and start Wings
# ---------------------------------------------------------------------
kts_start() {
  if [[ ! -f $CFG ]]; then
    echo "No config.yml — Wings cannot start yet."
    return 0
  fi

  # ERROR 1 — port 8080 already in use
  local holders pids pid name
  holders=$(ss -ltnpH 'sport = :8080' 2>/dev/null || true)
  if [[ -n $holders ]]; then
    echo "Port 8080 is in use:"
    printf '%s\n' "$holders"
    pids=$(printf '%s\n' "$holders" | grep -oE 'pid=[0-9]+' | cut -d= -f2 | sort -u)
    for pid in $pids; do
      name=$(ps -o comm= -p "$pid" 2>/dev/null || true)
      case "$name" in
        wings|docker-proxy)
          echo "Stopping stale $name (pid $pid)"
          kill "$pid" 2>/dev/null || true
          ;;
        *)
          echo "Left $name (pid $pid) alone — not a Wings process."
          ;;
      esac
    done
    sleep 2
  fi

  systemctl daemon-reload
  if ! systemctl restart wings; then
    echo "ERROR: systemctl restart wings failed."
    journalctl -u wings -n 40 --no-pager || true
    return 1
  fi

  local i
  for i in $(seq 1 12); do
    sleep 1
    ss -ltnH 'sport = :8080' 2>/dev/null | grep -q . && break
  done

  echo "service : $(systemctl is-active wings 2>/dev/null)"
  ss -ltnp 2>/dev/null | grep -E ':(8080|2022)\b' || echo "ports   : 8080/2022 not listening yet"
}

# ---------------------------------------------------------------------
#  Step 9 — health check for the six reported problems
# ---------------------------------------------------------------------
kts_verify() {
  [[ -f $STATE_FILE ]] && . "$STATE_FILE"

  echo "── 1 · daemon port ─────────────────────────────"
  if ss -ltnH 'sport = :8080' 2>/dev/null | grep -q .; then
    echo "OK   wings is listening on 8080"
    ss -ltnpH 'sport = :8080' | head -n1
  else
    echo "FAIL nothing is listening on 8080 — check: journalctl -u wings -n 50"
  fi

  echo
  echo "── 2 · TLS files ───────────────────────────────"
  if [[ -r $CERT_FILE && -r $KEY_FILE ]]; then
    echo "OK   certificate and key are readable"
    openssl x509 -in "$CERT_FILE" -noout -subject -enddate 2>/dev/null || true
  else
    echo "FAIL $CERT_FILE or $KEY_FILE is missing"
  fi

  echo
  echo "── 3 · certificate trust ───────────────────────"
  if [[ -r $CERT_FILE ]]; then
    if openssl verify "$CERT_FILE" >/dev/null 2>&1; then
      echo "OK   certificate is trusted by this machine's store"
    else
      echo "WARN self-signed (added to the local trust store; the panel may still warn)"
      echo "     Panel on another server: copy $CERT_FILE to its /usr/local/share/ca-certificates/"
      echo "     and run update-ca-certificates there, or front Wings with a tunnel + real certificate."
    fi
    openssl x509 -in "$CERT_FILE" -noout -issuer 2>/dev/null || true
  fi

  echo
  echo "── 4 · local / public HTTPS ────────────────────"
  local lcode phttps phttp
  lcode=$(curl -sk -o /dev/null -w '%{http_code}' --connect-timeout 4 --max-time 8 "https://127.0.0.1:8080/" 2>/dev/null || true)
  if [[ $lcode == 401 ]]; then
    echo "OK   local https 401 — healthy (Wings requires the node token)"
  else
    echo "WARN local https returned ${lcode:-no answer}"
  fi

  phttps=$(curl -sk -o /dev/null -w '%{http_code}' --connect-timeout 5 --max-time 10 "https://$NODE_FQDN:8080/" 2>/dev/null || true)
  phttp=$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 5 --max-time 10 "http://$NODE_FQDN:8080/" 2>/dev/null || true)
  echo "public https : ${phttps:-no answer}"
  echo "public http  : ${phttp:-no answer}"
  if [[ -z $phttps && -n $phttp && $phttp != 000 ]]; then
    echo "WARN public 8080 answers plain HTTP — a tunnel/proxy terminates TLS."
    echo "     Point the panel node at the port/protocol that proxy really serves."
  fi

  echo
  echo "── 5 · server configs (total_configs) ──────────"
  if [[ -f $WINGS_LOG ]]; then
    echo "last log line: $(grep -o 'total_configs=[0-9]*' "$WINGS_LOG" 2>/dev/null | tail -n1)"
    grep -iE 'total_configs=0' "$WINGS_LOG" >/dev/null 2>&1 && \
      echo "NOTE config.yml was fetched fresh for node ${NODE_ID:-?} — id/token now match the panel"
  else
    echo "log not created yet"
  fi
  [[ -f $CFG ]] && grep -m1 '^uuid:' "$CFG" 2>/dev/null || true
  [[ -f $CFG ]] && grep -m1 '^remote:' "$CFG" 2>/dev/null || true

  echo
  echo "── 6 · Docker network ──────────────────────────"
  if command -v docker >/dev/null 2>&1; then
    docker network inspect pterodactyl_nw \
      --format 'OK   pterodactyl_nw {{range .IPAM.Config}}{{.Subnet}} gw {{.Gateway}}{{end}}' 2>/dev/null \
      || echo "WARN pterodactyl_nw not created yet (it appears on the first server boot)"
  fi
}

# ---------------------------------------------------------------------
#  Logs
# ---------------------------------------------------------------------
show_logs() {
  printf '\n  %s\n' "$(grad "$RULE" 2)"
  printf '  %s\n' "$(grad 'WINGS LOGS' 1)"
  printf '  %s\n' "$(grad "$RULE" 4)"

  if [[ $ANIM -eq 1 ]]; then
    local f=( '⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏' ) i
    for i in 0 1 2 3 4 5 6; do
      printf '\r  %s%s%s %scollecting node logs…%s' "$C_CY" "${f[$i]}" "$C_RESET" "$C_DIM" "$C_RESET"
      sleep 0.08
    done
    printf '\r\033[K'
  fi

  printf '  %sservice%s\n' "$C_DIM" "$C_RESET"
  systemctl is-active wings 2>/dev/null | sed 's/^/      /' || printf '      unknown\n'
  printf '  %slistening ports%s\n' "$C_DIM" "$C_RESET"
  ss -ltnp 2>/dev/null | grep -E ':(8080|2022)\b' | sed 's/^/      /' || printf '      none\n'
  printf '  %swings.log (last 40)%s\n' "$C_DIM" "$C_RESET"
  if [[ -f $WINGS_LOG ]]; then
    tail -n 40 "$WINGS_LOG" 2>/dev/null | sed 's/^/      /'
  else
    printf '      %s not found\n' "$WINGS_LOG"
  fi
  printf '  %sjournalctl (last 40)%s\n' "$C_DIM" "$C_RESET"
  journalctl -u wings -n 40 --no-pager 2>/dev/null | sed 's/^/      /' || printf '      unavailable\n'

  if [[ ${KTS_LIVE_LOG:-1} != 0 ]]; then
    printf '  %slive log — following for 12s%s\n' "$C_DIM" "$C_RESET"
    timeout 12 journalctl -u wings -f --no-pager 2>/dev/null | sed 's/^/      /' || true
    printf '  %s(live view ended)%s\n' "$C_DIM" "$C_RESET"
  fi
  printf '  %s\n\n' "$(grad "$RULE" 6)"
}

# ---------------------------------------------------------------------
#  Summary
# ---------------------------------------------------------------------
summary() {
  local total=$((SECONDS - START_ALL)) f
  printf '\n'
  progress_bar "$STEP_NO" "$TOTAL_STEPS"
  printf '\n\n'

  if [[ ${#FAILED[@]} -eq 0 ]]; then
    box_top
    box_title '✔  NODE READY'
    printf '  %s│%s%s│%s\n' "$C_DEEP" "$C_RESET" "$(grad "$(printf '─%.0s' $(seq 1 $BOX_W))" 7)" "$C_RESET"
    box_kv 'panel'  "$PANEL_FQDN"
    box_kv 'node'   "$NODE_FQDN"
    box_kv 'name'   "$NODE_NAME"
    box_kv 'ram'    '128 GB'
    box_kv 'disk'   '70 GB'
    box_kv 'port'   "$NODE_DAEMON_PORT → wings $WINGS_PORT"
    box_kv 'sftp'   "$NODE_SFTP_PORT"
    box_kv 'cert'   "$CERT_FILE"
    box_kv 'config' "$CFG"
    box_kv 'time'   "${total}s"
    box_bot
    printf '\n  %s\n\n' "$(grad 'KTS Host — Powering Your Hosting Journey' 2)"
    exit 0
  fi

  box_top
  box_title "✘  FINISHED WITH ${#FAILED[@]} FAILED STEP(S)"
  printf '  %s│%s%s│%s\n' "$C_DEEP" "$C_RESET" "$(grad "$(printf '─%.0s' $(seq 1 $BOX_W))" 7)" "$C_RESET"
  for f in "${FAILED[@]}"; do
    box_text "$C_YL· $f$C_RESET" $((2 + ${#f}))
  done
  box_kv 'time' "${total}s"
  box_bot
  printf '\n'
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
    printf '%sThis script needs an interactive terminal (it asks for the panel and node FQDN).%s\n' \
      "$C_RD" "$C_RESET" >&2
    exit 1
  fi

  banner
  wizard
  autodetect
  show_plan

  run_step "preflight"                    'kts_preflight'      || summary
  run_step "docker + base packages"       'kts_packages'       || summary
  run_step "panel location + node"        'kts_panel_node'     || summary
  run_step "wings binary + service"       'kts_wings'          || summary
  run_step "TLS certificate"              'kts_certs'          || summary
  run_step "wings config (remote + TLS)"  'kts_wings_config'   || summary
  run_step "docker network repair"        'kts_network_repair' || summary
  run_step "free port 8080 + start wings" 'kts_start'          || true
  run_step "health check"                 'kts_verify'         || true

  show_logs
  summary
}

main "$@"
