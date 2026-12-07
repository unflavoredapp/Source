#!/usr/bin/env bash
# Phone-worker API CLI for Decrypt.team — capacity, jobs, heartbeat, wake stream.
#
# Usage:
#   export UNL_ADMIN_TOKEN=…   # from /opt/unl-license-api/.env (needed for list)
#   ./scripts/phone-worker.sh online
#   ./scripts/phone-worker.sh list
#   ./scripts/phone-worker.sh status AS-XXXXX-XXX-XX
#   ./scripts/phone-worker.sh beat   AS-XXXXX-XXX-XX [--armed|--disarmed] [--busy|--idle] …
#   ./scripts/phone-worker.sh pending AS-XXXXX-XXX-XX
#   ./scripts/phone-worker.sh queue  AS-XXXXX-XXX-XX --adam 389801252 --version-id EVID [--name App] [--version 1.2]
#   ./scripts/phone-worker.sh job    job_…
#   ./scripts/phone-worker.sh claim  AS-XXXXX-XXX-XX job_…
#   ./scripts/phone-worker.sh listen AS-XXXXX-XXX-XX
#   ./scripts/phone-worker.sh download job_… [out.ipa]
#   ./scripts/phone-worker.sh stats
#   ./scripts/phone-worker.sh watch [seconds] [--workers]
#
# Env:
#   UNL_API_BASE     default https://decrypt.team
#   UNL_ADMIN_TOKEN  bearer for admin list (optional auto-load from /opt/unl-license-api/.env)
set -euo pipefail

BASE="${UNL_API_BASE:-https://decrypt.team}"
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

Capacity / presence:
  online                         Public capacity (online / busy / armed / idle)
  stats                          Platform stats (+ phoneWorkersOnline / Busy)
  list                           Admin list of installs with worker beats
  status <code>                  Worker status + pending count for one AS License
  beat <code> [options]          POST a heartbeat (smoke / force presence)
  watch [seconds] [--workers]    Poll online (or admin list) every N seconds

Jobs:
  pending <code>                 Pending web-decrypt jobs for that phone
  queue <code> --adam ID --version-id EVID [--name] [--version] [--bundle] [--artwork URL]
  job <id>                       Poll web decrypt / job status (+ download path)
  claim <code> <id>              Phone claims a pending job
  listen <code>                  SSE wake stream for pending jobs (Ctrl-C to stop)
  download <id> [file.ipa]       Download completed IPA artifact

Beat options:
  --armed / --disarmed           Worker armed flag (default --armed)
  --busy / --idle                Busy flag (default --idle)
  --status TEXT                  Free-form status string
  --job ID                       Active job id
  --link TEXT                    Link hint (wifi / cellular / other)
  --system VERSION               iOS version string
  --version VER / --build N      App version / build

Env: UNL_API_BASE  UNL_ADMIN_TOKEN  UNL_ENV_FILE
EOF
}

cmd_online() {
  curl_json GET "/v1/worker/online" | json_out
}

cmd_stats() {
  curl_json GET "/v1/platform/stats" | json_out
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

cmd_job() {
  local id="${1:-}"
  if [[ -z "$id" ]]; then
    echo "job id required." >&2
    exit 1
  fi
  # Prefer web decrypt view (includes downloadPath); fall back to raw /v1/jobs/:id.
  local body status
  body="$(curl -sS -w '\n%{http_code}' "${BASE}/v1/web/decrypt/${id}" -H "Accept: application/json")"
  status="$(printf '%s' "$body" | tail -n1)"
  body="$(printf '%s' "$body" | sed '$d')"
  if [[ "$status" == "200" ]]; then
    printf '%s\n' "$body" | json_out
    return 0
  fi
  curl_json GET "/v1/jobs/${id}" | json_out
}

cmd_claim() {
  local code job
  code="$(need_code "${1:-}")"
  job="${2:-}"
  if [[ -z "$job" ]]; then
    echo "Usage: $0 claim <code> <jobId>" >&2
    exit 1
  fi
  curl_json POST "/v1/jobs/${job}/claim" \
    -H "Content-Type: application/json" \
    -H "X-AS-Code: ${code}" \
    -d "{\"code\":\"${code}\"}" | json_out
}

cmd_listen() {
  local code
  code="$(need_code "${1:-}")"
  echo "Listening ${BASE}/v1/jobs/pending/stream (code=${code}) — Ctrl-C to stop" >&2
  curl -sSN "${BASE}/v1/jobs/pending/stream?code=${code}" \
    -H "Accept: text/event-stream" \
    -H "X-AS-Code: ${code}"
}

cmd_download() {
  local id="${1:-}"
  local out="${2:-}"
  if [[ -z "$id" ]]; then
    echo "job id required." >&2
    exit 1
  fi
  if [[ -z "$out" ]]; then
    out="${id}.ipa"
  fi
  echo "→ ${out}" >&2
  curl -sS -L -f -o "$out" "${BASE}/v1/web/decrypt/${id}/download"
  echo "saved ${out} ($(wc -c <"$out" | tr -d ' ') bytes)" >&2
}

cmd_queue() {
  local code
  code="$(need_code "${1:-}")"
  shift || true

  local adam="" evid="" name="" ver="" bundle="" artwork=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --adam|--adam-id|--id) adam="${2:-}"; shift 2 ;;
      --version-id|--evid|--versionId) evid="${2:-}"; shift 2 ;;
      --name|--track|--track-name) name="${2:-}"; shift 2 ;;
      --version|--version-string) ver="${2:-}"; shift 2 ;;
      --bundle|--bundle-id) bundle="${2:-}"; shift 2 ;;
      --artwork) artwork="${2:-}"; shift 2 ;;
      -h|--help)
        echo "Usage: $0 queue <code> --adam ID --version-id EVID [--name App] [--version 1.2] [--bundle id] [--artwork URL]" >&2
        exit 0
        ;;
      *)
        echo "Unknown queue option: $1" >&2
        exit 1
        ;;
    esac
  done

  if [[ -z "$adam" || -z "$evid" ]]; then
    echo "queue requires --adam <App Store id> and --version-id <evid>." >&2
    exit 1
  fi

  local payload
  if command -v jq >/dev/null 2>&1; then
    payload="$(
      jq -n \
        --arg code "$code" \
        --arg adamId "$adam" \
        --arg versionId "$evid" \
        --arg trackName "$name" \
        --arg versionString "$ver" \
        --arg bundleId "$bundle" \
        --arg artworkUrl "$artwork" \
        '{
          code: $code,
          adamId: $adamId,
          versionId: $versionId
        }
        + (if $trackName == "" then {} else {trackName: $trackName} end)
        + (if $versionString == "" then {} else {versionString: $versionString} end)
        + (if $bundleId == "" then {} else {bundleId: $bundleId} end)
        + (if $artworkUrl == "" then {} else {artworkUrl: $artworkUrl} end)'
    )"
  else
    payload="$(printf '{"code":"%s","adamId":"%s","versionId":"%s"' \
      "$code" "${adam//\"/\\\"}" "${evid//\"/\\\"}")"
    [[ -n "$name" ]] && payload+="$(printf ',"trackName":"%s"' "${name//\"/\\\"}")"
    [[ -n "$ver" ]] && payload+="$(printf ',"versionString":"%s"' "${ver//\"/\\\"}")"
    [[ -n "$bundle" ]] && payload+="$(printf ',"bundleId":"%s"' "${bundle//\"/\\\"}")"
    [[ -n "$artwork" ]] && payload+="$(printf ',"artworkUrl":"%s"' "${artwork//\"/\\\"}")"
    payload+='}'
  fi

  curl_json POST "/v1/web/decrypt" \
    -H "Content-Type: application/json" \
    -H "X-AS-Code: ${code}" \
    -d "$payload" | json_out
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
  local interval=5
  local mode=online
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --workers|--list|--admin) mode=workers; shift ;;
      --online) mode=online; shift ;;
      --stats) mode=stats; shift ;;
      -h|--help)
        echo "Usage: $0 watch [seconds] [--online|--workers|--stats]" >&2
        exit 0
        ;;
      *)
        if [[ "$1" =~ ^[0-9]+$ ]]; then
          interval="$1"
          shift
        else
          echo "Unknown watch option: $1" >&2
          exit 1
        fi
        ;;
    esac
  done
  if [[ "$interval" -lt 1 ]]; then
    echo "watch interval must be a positive integer (seconds)." >&2
    exit 1
  fi
  if [[ "$mode" == "workers" ]]; then
    need_admin
  fi
  echo "Watching ${mode} on ${BASE} every ${interval}s (Ctrl-C to stop)" >&2
  while true; do
    printf '[%s] ' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    case "$mode" in
      online)
        if command -v jq >/dev/null 2>&1; then
          curl_json GET "/v1/worker/online" | jq -c '{online,busy,armed,idle,at}'
        else
          curl_json GET "/v1/worker/online"; echo
        fi
        ;;
      stats)
        if command -v jq >/dev/null 2>&1; then
          curl_json GET "/v1/platform/stats" | jq -c '{phoneWorkersOnline,phoneWorkersBusy,totalDecrypts,onlineNow,live}'
        else
          curl_json GET "/v1/platform/stats"; echo
        fi
        ;;
      workers)
        if command -v jq >/dev/null 2>&1; then
          curl_json GET "/admin/workers" -H "Authorization: Bearer ${UNL_ADMIN_TOKEN}" \
            | jq -c '{online,count,items:[.items[]|{code,online:.worker.online,armed:.worker.armed,busy:.worker.busy,status:.worker.status,beat:.worker.lastBeatAt}]}'
        else
          curl_json GET "/admin/workers" -H "Authorization: Bearer ${UNL_ADMIN_TOKEN}"; echo
        fi
        ;;
    esac
    sleep "$interval"
  done
}

main() {
  local cmd="${1:-}"
  shift || true
  case "$cmd" in
    online) cmd_online "$@" ;;
    stats|platform) cmd_stats "$@" ;;
    list|workers|ls) cmd_list "$@" ;;
    status|stat) cmd_status "$@" ;;
    beat|heartbeat|ping) cmd_beat "$@" ;;
    pending|jobs) cmd_pending "$@" ;;
    queue|enqueue|decrypt) cmd_queue "$@" ;;
    job|poll) cmd_job "$@" ;;
    claim) cmd_claim "$@" ;;
    listen|wake|stream) cmd_listen "$@" ;;
    download|dl|get) cmd_download "$@" ;;
    watch|poll-online) cmd_watch "$@" ;;
    -h|--help|help|"") usage; [[ -n "$cmd" ]] || exit 1 ;;
    *)
      echo "Unknown command: $cmd" >&2
      usage >&2
      exit 1
      ;;
  esac
}

main "$@"
