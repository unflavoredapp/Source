#!/usr/bin/env bash
# Phone-worker API CLI — capacity, admin list, status, heartbeat, pending jobs.
#
# Usage:
#   export UNL_ADMIN_TOKEN=…   # from /opt/unl-license-api/.env (needed for list)
#   ./scripts/phone-worker.sh online
#   ./scripts/phone-worker.sh list
#   ./scripts/phone-worker.sh status AS-XXXXX-XXX-XX
#   ./scripts/phone-worker.sh beat   AS-XXXXX-XXX-XX [--armed|--disarmed] [--busy|--idle] [--status TEXT] [--job ID] [--link wifi]
#   ./scripts/phone-worker.sh pending AS-XXXXX-XXX-XX
#   ./scripts/phone-worker.sh watch [seconds]
#
# Env:
#   UNL_API_BASE     default https://airshare.lol
#   UNL_ADMIN_TOKEN  bearer for admin list (optional auto-load from /opt/unl-license-api/.env)
set -euo pipefail

BASE="${UNL_API_BASE:-https://airshare.lol}"
BASE="${BASE%/}"

load_admin_token() {
  if [[ -n "${UNL_ADMIN_TOKEN:-}" ]]; then
    return 0
  fi
  local env_file="${UNL_ENV_FILE:-/opt/unl-license-api/.env}"
  if [[ -r "$env_file" ]]; then
    # Strip wrapping quotes — .env often has UNL_ADMIN_TOKEN="…"
    UNL_ADMIN_TOKEN="$(
      grep -E '^UNL_ADMIN_TOKEN=' "$env_file" | head -1 | cut -d= -f2- \
        | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//"
    )"
    export UNL_ADMIN_TOKEN
  fi
}

need_admin() {
  load_admin_token
  if [[ -z "${UNL_ADMIN_TOKEN:-}" ]]; then
    echo "Set UNL_ADMIN_TOKEN (same token as the web panel), or place it in /opt/unl-license-api/.env." >&2
    exit 1
  fi
}

need_code() {
  local code="${1:-}"
  if [[ -z "$code" ]]; then
    echo "AS License code required (AS-XXXXX-XXX-XX)." >&2
    exit 1
  fi
  printf '%s' "$code" | tr '[:lower:]' '[:upper:]'
}

json_out() {
  if command -v jq >/dev/null 2>&1; then
    jq .
  else
    cat
  fi
}

curl_json() {
  local method="$1"
  local path="$2"
  shift 2
  curl -sS -X "$method" "${BASE}${path}" \
    -H "Accept: application/json" \
    "$@"
}

usage() {
  cat <<EOF
Phone worker CLI — ${BASE}

Commands:
  online                         Public capacity (online / busy / armed / idle)
  list                           Admin list of installs with worker beats
  status <code>                  Worker status + pending count for one AS License
  beat <code> [options]          POST a heartbeat (smoke / force presence)
  pending <code>                 Pending web-decrypt jobs for that phone
  watch [seconds]                Poll online every N seconds (default 5)

Beat options:
  --armed / --disarmed           Worker armed flag (default --armed)
  --busy / --idle                Busy flag (default --idle)
  --status TEXT                  Free-form status string
  --job ID                       Active job id (empty clears)
  --link TEXT                    Link hint (wifi / cellular / other)
  --system VERSION               iOS version string
  --version VER / --build N      App version / build

Env: UNL_API_BASE  UNL_ADMIN_TOKEN  UNL_ENV_FILE
EOF
}

cmd_online() {
  curl_json GET "/v1/worker/online" | json_out
}

cmd_list() {
  need_admin
  curl_json GET "/admin/workers" \
    -H "Authorization: Bearer ${UNL_ADMIN_TOKEN}" | json_out
}

cmd_status() {
  local code
  code="$(need_code "${1:-}")"
  curl_json GET "/v1/worker/status" \
    -H "X-AS-Code: ${code}" | json_out
}

cmd_pending() {
  local code
  code="$(need_code "${1:-}")"
  curl_json GET "/v1/jobs/pending" \
    -H "X-AS-Code: ${code}" | json_out
}

cmd_beat() {
  local code
  code="$(need_code "${1:-}")"
  shift || true

  local armed=true busy=false status="" job="" link="" sys="" ver="" build=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --armed) armed=true; shift ;;
      --disarmed) armed=false; shift ;;
      --busy) busy=true; shift ;;
      --idle) busy=false; shift ;;
      --status) status="${2:-}"; shift 2 ;;
      --job) job="${2:-}"; shift 2 ;;
      --link) link="${2:-}"; shift 2 ;;
      --system) sys="${2:-}"; shift 2 ;;
      --version) ver="${2:-}"; shift 2 ;;
      --build) build="${2:-}"; shift 2 ;;
      -h|--help) usage; exit 0 ;;
      *)
        echo "Unknown beat option: $1" >&2
        exit 1
        ;;
    esac
  done

  local payload
  payload="$(
    if command -v jq >/dev/null 2>&1; then
      jq -n \
        --arg code "$code" \
        --argjson armed "$armed" \
        --argjson busy "$busy" \
        --arg status "$status" \
        --arg job "$job" \
        --arg link "$link" \
        --arg systemVersion "$sys" \
        --arg version "$ver" \
        --arg build "$build" \
        '{
          code: $code,
          armed: $armed,
          busy: $busy
        }
        + (if $status == "" then {} else {status: $status} end)
        + (if $job == "" then {} else {jobId: $job} end)
        + (if $link == "" then {} else {link: $link} end)
        + (if $systemVersion == "" then {} else {systemVersion: $systemVersion} end)
        + (if $version == "" then {} else {version: $version} end)
        + (if $build == "" then {} else {build: $build} end)'
    else
      # Minimal JSON without jq (status/job/link omitted unless set via crude printf)
      printf '{"code":"%s","armed":%s,"busy":%s' "$code" "$armed" "$busy"
      [[ -n "$status" ]] && printf ',"status":"%s"' "${status//\"/\\\"}"
      [[ -n "$job" ]] && printf ',"jobId":"%s"' "${job//\"/\\\"}"
      [[ -n "$link" ]] && printf ',"link":"%s"' "${link//\"/\\\"}"
      [[ -n "$sys" ]] && printf ',"systemVersion":"%s"' "${sys//\"/\\\"}"
      [[ -n "$ver" ]] && printf ',"version":"%s"' "${ver//\"/\\\"}"
      [[ -n "$build" ]] && printf ',"build":"%s"' "${build//\"/\\\"}"
      printf '}'
    fi
  )"

  curl_json POST "/v1/worker/heartbeat" \
    -H "Content-Type: application/json" \
    -H "X-AS-Code: ${code}" \
    -d "$payload" | json_out
}

cmd_watch() {
  local interval="${1:-5}"
  if ! [[ "$interval" =~ ^[0-9]+$ ]] || [[ "$interval" -lt 1 ]]; then
    echo "watch interval must be a positive integer (seconds)." >&2
    exit 1
  fi
  echo "Watching ${BASE}/v1/worker/online every ${interval}s (Ctrl-C to stop)" >&2
  while true; do
    printf '[%s] ' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    if command -v jq >/dev/null 2>&1; then
      curl_json GET "/v1/worker/online" | jq -c '{online,busy,armed,idle,at}'
    else
      curl_json GET "/v1/worker/online"
      echo
    fi
    sleep "$interval"
  done
}

main() {
  local cmd="${1:-}"
  shift || true
  case "$cmd" in
    online) cmd_online "$@" ;;
    list|workers|ls) cmd_list "$@" ;;
    status|stat) cmd_status "$@" ;;
    beat|heartbeat|ping) cmd_beat "$@" ;;
    pending|jobs) cmd_pending "$@" ;;
    watch|poll) cmd_watch "$@" ;;
    -h|--help|help|"") usage; [[ -n "$cmd" ]] || exit 1 ;;
    *)
      echo "Unknown command: $cmd" >&2
      usage >&2
      exit 1
      ;;
  esac
}

main "$@"
