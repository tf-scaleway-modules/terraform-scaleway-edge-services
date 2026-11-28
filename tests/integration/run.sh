#!/usr/bin/env bash
# Integration test of the module against a real Scaleway account (terraform-testing).
#
#   MODE=owner tests/integration/run.sh   owner keys (SCW_ACCESS_KEY, SCW_SECRET_KEY)
#   MODE=complete tests/integration/run.sh  examples/complete instead of the fixture (same guards and checks)
#   MODE=least tests/integration/run.sh   least-privilege keys; prints SKIPPED when
#                                         SCW_ACCESS_KEY_LEAST / SCW_SECRET_KEY_LEAST are unset
#
# Environment:
#   SCW_ACCESS_KEY, SCW_SECRET_KEY, SCW_DEFAULT_PROJECT_ID   credentials and project (read by tofu and scw)
#   RUN_SUFFIX     optional, default the epoch (the CI workflow passes the GitHub run ID)
#   ORIGIN_MODE    object_acl (default: private bucket, public-read on the single test object) or website
#                  (private bucket and object behind the bucket website: Edge got AccessDenied in the 2026-11-28 test)
#
# Safety: the fixture subscribes the Edge Services plan of the PROJECT, so the run
# aborts unless the project has no plan ("unknown_name") and no pipeline, checks it
# again right before apply, and fails if the plan is not back to "unknown_name"
# after destroy (a leftover subscription bills monthly). Its only DNS record is a
# CNAME under tfmod-it in leminnov.net with this run's suffix: the plan JSON is
# checked before apply. Everything is destroyed on exit, also on failure or
# interruption. The leftover check only lists, never deletes. No credential is ever
# printed or passed as an argument.
set -euo pipefail
set +x
umask 077

mode=${MODE:?set MODE to owner, complete or least}
case $mode in
  owner | complete) ;;
  least)
    if [ -z "${SCW_ACCESS_KEY_LEAST:-}" ] || [ -z "${SCW_SECRET_KEY_LEAST:-}" ]; then
      echo "integration[least]: SKIPPED, SCW_ACCESS_KEY_LEAST / SCW_SECRET_KEY_LEAST are not set (TESTING.md)"
      exit 0
    fi
    export SCW_ACCESS_KEY=$SCW_ACCESS_KEY_LEAST SCW_SECRET_KEY=$SCW_SECRET_KEY_LEAST
    ;;
  *)
    echo "integration[$mode]: FAIL: MODE must be owner, complete or least" >&2
    exit 1
    ;;
esac
: "${SCW_ACCESS_KEY:?set SCW_ACCESS_KEY (see TESTING.md)}" "${SCW_SECRET_KEY:?set SCW_SECRET_KEY}" "${SCW_DEFAULT_PROJECT_ID:?set SCW_DEFAULT_PROJECT_ID}"
export SCW_DEFAULT_REGION=fr-par SCW_DEFAULT_ZONE=fr-par-1
origin_mode=${ORIGIN_MODE:-object_acl}
project=$SCW_DEFAULT_PROJECT_ID
dns_zone=leminnov.net

suffix=$(printf '%s' "${RUN_SUFFIX:-$(date +%s)}" | tr -c 'a-zA-Z0-9-' '-')
suffix="${suffix%-}-$mode"
prefix=tfmod-edge-services-it-$suffix
record_name=edge-$suffix.edge.tfmod-it
fqdn=$record_name.$dns_zone

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
work=$(mktemp -d)
state=$work/terraform.tfstate
statearg=()
if [ "$mode" = complete ]; then
  # examples/complete has no backend: the state goes to a file under $work.
  dir=$root/examples/complete
  marker="edge-services module test"
  statearg=(-state="$state")
  export TF_VAR_name=$prefix TF_VAR_plan_name=starter
  export TF_VAR_domain="{ zone = \"$dns_zone\", record_name = \"$record_name\" }"
else
  dir=$root/tests/integration
  marker="tfmod-edge-services-it $suffix"
fi
export TF_IN_AUTOMATION=1 TF_INPUT=0 TF_DATA_DIR=$work/.terraform TF_VAR_suffix=$suffix TF_VAR_origin_mode=$origin_mode

log() { echo "integration[$mode]: $*"; }
fail() {
  echo "integration[$mode]: FAIL: $*" >&2
  exit 1
}

# tofu in $dir; the commands that read or write the state get the state file when the
# configuration has no backend block (MODE=complete).
tf() {
  local c=$1
  shift
  case $c in
    plan | apply | destroy | output) tofu -chdir="$dir" "$c" "${statearg[@]}" "$@" ;;
    *) tofu -chdir="$dir" "$c" "$@" ;;
  esac
}

# The needles of the leak proof: the real secret key of the run (the only credential
# the module and the fixture touch; nothing else is secret) and a private-key marker.
# Written to a 0600 file under $work, searched with grep -f so they never reach argv.
printf '%s\nPRIVATE KEY\n' "$SCW_SECRET_KEY" >"$work/needles"

# Fails when a needle appears in the file $1.
contains_secret() { grep -qF -f "$work/needles" "$1"; }
assert_no_secret() {
  if contains_secret "$1"; then
    fail "a credential or private key appears in $2"
  fi
}

# Positive control: the search must be able to fail. A temp file holding a needle
# must be flagged, otherwise a broken search would pass every check.
self_test() {
  { printf 'noise '; printf '%s' "$SCW_SECRET_KEY"; printf ' noise\n'; } >"$work/selftest.txt"
  contains_secret "$work/selftest.txt" || fail "self-test: the search does not detect a planted secret key"
  printf 'noise PRIVATE KEY noise\n' >"$work/selftest.txt"
  contains_secret "$work/selftest.txt" || fail "self-test: the search does not detect a planted key marker"
  rm -f "$work/selftest.txt"
  log "self-test: the leak search detects a planted secret key and key marker"
}

# --- singleton and listing helpers (read only) --------------------------------

current_plan() {
  scw edge-services plan get project-id="$project" -o json | python3 -I -c 'import json,sys; print(json.load(sys.stdin).get("plan_name",""))'
}

pipeline_count() {
  scw edge-services pipeline list project-id="$project" -o json | python3 -I -c 'import json,sys; print(len(json.load(sys.stdin) or []))'
}

# P3: the project subscription is a singleton the fixture subscribes and cancels.
assert_pristine() {
  local plan n
  plan=$(current_plan) || fail "cannot read the Edge Services plan ($1)"
  n=$(pipeline_count) || fail "cannot list the pipelines ($1)"
  if [ "$plan" != unknown_name ] || [ "$n" -ne 0 ]; then
    fail "($1) the project is not pristine: plan '$plan', $n pipeline(s); the fixture would overwrite or cancel an existing subscription, refusing to run"
  fi
}

list_leftovers() {
  echo "integration[$mode]: resources of this run ($prefix, $fqdn):" >&2
  { scw edge-services pipeline list project-id="$project" name="$prefix" -o json 2>&1 | python3 -I -c '
import json, sys
for i in json.load(sys.stdin) or []:
    print("  pipeline %s (%s, %s)" % (i["id"], i["name"], i.get("status")))' >&2; } || echo "  listing failed (pipelines)" >&2
  { scw object bucket list -o json 2>&1 | python3 -I -c '
import json, sys
for b in json.load(sys.stdin) or []:
    if b.get("name", "").startswith(sys.argv[1]):
        print("  bucket %s" % b["name"])' "$prefix" >&2; } || echo "  listing failed (buckets)" >&2
  { scw dns record list dns-zone="$dns_zone" name="$record_name" -o json 2>&1 | python3 -I -c '
import json, sys
for r in json.load(sys.stdin) or []:
    print("  DNS RECORD STILL PRESENT: %s %s -> %s (remove it by hand, only this record)" % (r["name"], r["type"], r["data"]))' >&2; } || echo "  listing failed (DNS records)" >&2
  echo "  current Edge Services plan: $(current_plan 2>/dev/null || echo 'listing failed')" >&2
}

# Prints the number of resources of this run; fails (status 2) when a listing fails, so
# an unreadable listing is never counted as "nothing left".
leftover_count() {
  local p b d
  p=$(scw edge-services pipeline list project-id="$project" name="$prefix" -o json | python3 -I -c 'import json,sys; print(len(json.load(sys.stdin) or []))') || return 2
  b=$(scw object bucket list -o json | python3 -I -c 'import json,sys; print(sum(1 for b in json.load(sys.stdin) or [] if b.get("name","").startswith(sys.argv[1])))' "$prefix") || return 2
  d=$(scw dns record list dns-zone="$dns_zone" name="$record_name" -o json | python3 -I -c 'import json,sys; print(len(json.load(sys.stdin) or []))') || return 2
  case $p$b$d in *[!0-9]* | '') return 2 ;; esac
  echo $((p + b + d))
}

# Guarded destroy: the destroy plan is saved, checked by the DNS scope guard (only the CNAME
# of this run may be deleted, $1 to $2 records) and that exact plan is applied. The plan can
# only be unsubscribed once the server has finished deleting the pipeline ("Can't delete plan
# while there is active pipeline"), so a failed attempt is re-planned and retried a few times.
do_destroy() {
  local attempt
  for attempt in 1 2 3 4; do
    if tf plan -destroy -no-color -out="$work/destroy.bin" >"$work/destroy-plan.txt" 2>&1; then
      # A retry may find the CNAME already deleted by the previous attempt: no minimum then.
      dns_scope_guard "$work/destroy.bin" delete "$([ "$attempt" -eq 1 ] && echo "$1" || echo 0)" "$2" || return 3
      if tf apply -no-color -auto-approve "$work/destroy.bin" >"$work/destroy.txt" 2>&1; then
        return 0
      fi
    else
      cp "$work/destroy-plan.txt" "$work/destroy.txt"
    fi
    log "destroy attempt $attempt failed, retrying in 30s"
    sleep 30
  done
  return 1
}

# After a destroy: the project subscription is a singleton that bills monthly, so it must be
# gone (FAIL otherwise), and nothing of this run may be left; an unreadable listing fails too.
post_destroy_checks() {
  local plan_after='' left
  for _ in 1 2 3 4 5 6 7 8; do
    plan_after=$(current_plan 2>/dev/null || echo unreadable)
    [ "$plan_after" = unknown_name ] && break
    sleep 15
  done
  if [ "$plan_after" != unknown_name ]; then
    list_leftovers
    echo "integration[$mode]: FAIL: the Edge Services plan of the project is '$plan_after' after destroy, not unknown_name: A SUBSCRIPTION IS LEFT BEHIND and bills monthly, cancel it with: scw edge-services plan delete project-id=<project>" >&2
    return 1
  fi
  log "plan back to unknown_name (no subscription left)"
  left=$(leftover_count) || {
    echo "integration[$mode]: FAIL: listing failed, leftovers unknown" >&2
    return 1
  }
  if [ "$left" -ne 0 ]; then
    list_leftovers
    echo "integration[$mode]: FAIL: $left resource(s) left over after destroy" >&2
    return 1
  fi
  log "no leftover named $prefix (pipelines, bucket, CNAME $record_name)"
}

destroyed=false
cleanup() {
  local rc=$?
  trap - EXIT INT TERM
  if ! $destroyed && [ -f "$state" ]; then
    log "destroying"
    if do_destroy 0 1; then
      if contains_secret "$work/destroy.txt"; then
        echo "integration[$mode]: FAIL: a credential appears in the destroy log" >&2
        rc=1
      fi
      post_destroy_checks || rc=1
    else
      grep -vF -f "$work/needles" "$work/destroy.txt" | tail -20 >&2 || true
      list_leftovers
      plan_now=$(current_plan 2>/dev/null || echo unreadable)
      if [ "$plan_now" != unknown_name ]; then
        echo "integration[$mode]: FAIL: the Edge Services plan of the project is '$plan_now', not unknown_name: A SUBSCRIPTION IS LEFT BEHIND and bills monthly (scw edge-services plan delete project-id=<project>, once no pipeline is left)" >&2
      fi
      # Keep only the state (it lists what is left): the needles file holds a copy of the secret key.
      find "$work" -mindepth 1 -maxdepth 1 ! -name 'terraform.tfstate' ! -name '.terraform' -exec rm -rf {} + 2>/dev/null || true
      echo "integration[$mode]: DESTROY FAILED; state kept in $work (TF_DATA_DIR=$work/.terraform): rerun the destroy from it, or delete the resources by hand" >&2
      echo "integration[$mode]: the Edge Services plan, the pipeline, the bucket and the CNAME $fqdn may still exist and the plan bills monthly" >&2
      exit 1
    fi
  fi
  rm -rf "$work"
  exit "$rc"
}
# An interrupted run exits with the signal status after the cleanup (never PASS).
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# --- plan guards ---------------------------------------------------------------

# P1: $1 is a saved plan, $2 the expected action (create or delete), $3 to $4 the number of
# domain record changes. Every domain record change must be a pure create or delete in
# leminnov.net, under tfmod-it, carrying this run's suffix; any other scaleway_domain_* change
# is refused. Returns 1 (message on stderr) when the plan is out of scope.
dns_scope_guard() {
  tofu -chdir="$dir" show -no-color -json "$1" >"$work/guard.json" || return 1
  python3 -I -c '
import json, sys
plan = json.load(open(sys.argv[1]))
zone, suffix, want, lo, hi = sys.argv[2], sys.argv[3], sys.argv[4], int(sys.argv[5]), int(sys.argv[6])
found = 0
for rc in plan.get("resource_changes", []):
    t, actions = rc["type"], rc["change"]["actions"]
    if t.startswith("scaleway_domain") and t != "scaleway_domain_record":
        if actions not in (["no-op"], ["read"]):
            sys.exit("%s: %s is not allowed, only the CNAME record of this run may change" % (rc["address"], t))
        continue
    if t != "scaleway_domain_record":
        continue
    found += 1
    if actions != [want]:
        sys.exit("domain record %s: action %s is not a pure %s" % (rc["address"], actions, want))
    ch = rc["change"]
    cfg = ch["after"] if want == "create" else ch["before"]
    name = cfg.get("name") or ""
    if cfg.get("dns_zone") != zone:
        sys.exit("domain record %s: dns_zone %r is not %s" % (rc["address"], cfg.get("dns_zone"), zone))
    if not (name.endswith(".tfmod-it") or name == "tfmod-it") or suffix not in name:
        sys.exit("domain record %s: name %r is not under tfmod-it with the run suffix" % (rc["address"], name))
if not lo <= found <= hi:
    sys.exit("expected %d to %d domain record %s, found %d" % (lo, hi, want, found))' "$work/guard.json" "$dns_zone" "$suffix" "$2" "$3" "$4" >&2 || {
    echo "integration[$mode]: DNS scope guard: the $2 plan touches DNS outside leminnov.net / tfmod-it / this run" >&2
    return 1
  }
  log "DNS scope guard ($2): CNAME under tfmod-it in $dns_zone carrying the run suffix, nothing else in DNS"
}

# The leak proof: nothing the module handles is secret; the credentials of the run
# and private-key text must be in no plan artifact, state, output or log.
secret_checks() {
  python3 -I -c '
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    for n in z.namelist():
        sys.stdout.buffer.write(z.read(n))' "$work/plan.bin" >"$work/plan.unzipped"
  assert_no_secret "$work/plan.bin" "the plan file"
  assert_no_secret "$work/plan.unzipped" "the plan file contents"
  assert_no_secret "$work/plan.json" "the plan JSON"
  assert_no_secret "$work/plan.txt" "the plan output"
  cp "$state" "$work/state.pulled"
  tofu -chdir="$dir" show -no-color -json "$state" >"$work/state.json"
  tf output -json >"$work/outputs.json"
  assert_no_secret "$work/state.pulled" "the raw state"
  assert_no_secret "$work/state.json" "the state JSON"
  assert_no_secret "$state" "the state file"
  assert_no_secret "$work/outputs.json" "the outputs"
  assert_no_secret "$work/apply.txt" "the apply log"
  log "no credential and no private key text in any plan artifact, state, output or log"
}

# Asserts what the server holds.
check_server() {
  local out stage
  tf output -json >"$work/outputs.json"
  out=$work/outputs.json
  default_fqdn=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["default_fqdn"]["value"])' "$out")
  scw edge-services pipeline get "$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["pipeline_id"]["value"])' "$out")" -o json >"$work/pipeline.json"
  for stage in waf dns tls backend cache; do
    scw edge-services "$stage-stage" get "$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["stage_ids"]["value"][sys.argv[2]])' "$out" "$stage")" -o json >"$work/stage-$stage.json"
  done
  current_plan >"$work/plan-name.txt"
  python3 -I -c '
import json, sys

def deep(o, key):
    """Every value stored under the given key anywhere in the JSON document."""
    found = []
    if isinstance(o, dict):
        for k, v in o.items():
            if k == key:
                found.append(v)
            found.extend(deep(v, key))
    elif isinstance(o, list):
        for v in o:
            found.extend(deep(v, key))
    return found

work, prefix, fqdn, bucket_mode = sys.argv[1:5]
load = lambda n: json.load(open("%s/%s" % (work, n)))
pipe = load("pipeline.json")
assert pipe["name"] == prefix, "pipeline name"
crit = [e for e in pipe.get("errors") or [] if e.get("severity") == "critical"]
assert not crit, "pipeline has critical errors: %s" % crit
waf = load("stage-waf.json")
assert "enable" in deep(waf, "mode"), "waf mode %s" % deep(waf, "mode")
assert 1 in deep(waf, "paranoia_level"), "waf paranoia level"
assert sorted(deep(waf, "rule_id")) == [920350, 942100], "waf exclusion rules %s" % deep(waf, "rule_id")
dns = load("stage-dns.json")
assert [fqdn] in deep(dns, "fqdns"), "dns fqdns %s" % deep(dns, "fqdns")
assert load("stage-tls.json") and True in deep(load("stage-tls.json"), "managed_certificate"), "tls managed certificate"
backend = load("stage-backend.json")
assert prefix in deep(backend, "bucket_name"), "backend bucket"
assert ("website" == bucket_mode) == (True in deep(backend, "is_website")), "backend is_website"
cache = load("stage-cache.json")
assert any(isinstance(v, (dict, int, str)) for v in deep(cache, "fallback_ttl")), "cache ttl"
plan = open("%s/plan-name.txt" % work).read().strip()
assert plan == "starter", "plan %s" % plan' "$work" "$prefix" "$fqdn" "$origin_mode" ||
    {
      echo "--- server documents (no secret in them) ---" >&2
      head -c 3000 "$work"/pipeline.json "$work"/stage-*.json >&2 || true
      fail "server-side assertions"
    }
  log "server: pipeline without critical error, WAF enable level 1 with rules 920350/942100, DNS $fqdn, managed TLS, bucket origin ($origin_mode), plan starter"
}

# The default endpoint <pipeline id>.svc.edge.scw.cloud serves the pipeline over HTTPS as soon as
# its DNS name exists (a few minutes): retry for up to 15 minutes.
smoke_check() {
  local deadline code url start
  url=https://$default_fqdn/index.html
  start=$(date +%s)
  deadline=$((start + 900))
  while :; do
    code=$(curl -sS --max-time 20 -o "$work/body.txt" -w '%{http_code}' "$url" 2>"$work/curl.err" || true)
    if [ "$code" = 200 ] && grep -qF "$marker" "$work/body.txt"; then
      log "HTTPS smoke check through the default endpoint: $url returned the test object after $(($(date +%s) - start))s"
      return 0
    fi
    if [ "$(date +%s)" -ge "$deadline" ]; then
      echo "last status '$code'; curl: $(head -c 300 "$work/curl.err")" >&2
      fail "HTTPS smoke check of $url did not return the test object within 15 minutes"
    fi
    sleep 15
  done
}

# The WAF in mode enable blocks an obvious XSS probe (CRS rule 941110, paranoia level 1).
waf_probe() {
  local deadline code
  deadline=$(($(date +%s) + 300))
  while :; do
    code=$(curl -sS --max-time 20 -o /dev/null -w '%{http_code}' -G --data-urlencode 'q=<script>alert(1)</script>' "https://$default_fqdn/index.html" 2>/dev/null || true)
    if [ "$code" = 403 ]; then
      log "WAF probe: an XSS payload through the default endpoint is blocked (403)"
      return 0
    fi
    if [ "$(date +%s)" -ge "$deadline" ]; then
      fail "WAF probe: the XSS payload was not blocked within 5 minutes (last status '$code')"
    fi
    sleep 15
  done
}

# The custom domain: the CNAME created by the fixture must lead to the pipeline, which must
# recognise the host (plain HTTP answers with a redirect to HTTPS on the same host).
custom_domain_check() {
  local deadline code location
  deadline=$(($(date +%s) + 300))
  while :; do
    code=$(curl -sS --max-time 20 -o /dev/null -w '%{http_code} %{redirect_url}' "http://$fqdn/index.html" 2>/dev/null || true)
    location=${code#* }
    if [ "${code%% *}" = 301 ] || [ "${code%% *}" = 302 ] || [ "${code%% *}" = 308 ]; then
      case $location in
        https://$fqdn/*) log "custom domain: http://$fqdn is routed through the CNAME to the pipeline and redirects to $location"; break ;;
      esac
    fi
    if [ "$(date +%s)" -ge "$deadline" ]; then
      fail "custom domain: http://$fqdn did not reach the pipeline within 5 minutes (last answer '$code')"
    fi
    sleep 15
  done
  # KNOWN ISSUE (TESTING.md): the managed certificate of the custom domain was not issued in the
  # 2026-11-28 tests (pipeline error dns_cname_dont_exist although the CNAME resolves), so the
  # HTTPS request on the custom domain is informational and never fails the run.
  code=$(curl -sS --max-time 20 -o "$work/custom.txt" -w '%{http_code}' "https://$fqdn/index.html" 2>/dev/null || true)
  if [ "$code" = 200 ] && grep -qF "$marker" "$work/custom.txt"; then
    log "custom domain HTTPS: https://$fqdn/index.html returned the test object (managed certificate issued)"
  else
    log "custom domain HTTPS: no certificate yet for $fqdn (status '$code'), known issue, not a failure"
  fi
}

second_plan_empty() {
  local rc=0
  tf plan -no-color -detailed-exitcode >"$work/plan2.txt" 2>&1 || rc=$?
  if [ "$rc" -ne 0 ]; then
    sed -n '/will be\|must be\|forces replacement/,+12p' "$work/plan2.txt" | grep -vF -f "$work/needles" >&2 || true
    fail "second plan is not empty (exit $rc)"
  fi
  assert_no_secret "$work/plan2.txt" "the second plan output"
  log "second plan empty (exit 0)"
}

self_test
assert_pristine "before plan"
if [ "$mode" = complete ]; then
  tofu -chdir="$dir" init -no-color >/dev/null
else
  tofu -chdir="$dir" init -no-color -backend-config="path=$state" >/dev/null
fi
tf plan -no-color -out="$work/plan.bin" >"$work/plan.txt"
log "planned"
dns_scope_guard "$work/plan.bin" create 1 1 || fail "DNS scope guard on the apply plan"
cp "$work/guard.json" "$work/plan.json"
assert_pristine "right before apply"
start=$(date +%s)
tf apply -no-color -auto-approve "$work/plan.bin" >"$work/apply.txt" 2>&1 || {
  grep -vF -f "$work/needles" "$work/apply.txt" | tail -25 >&2
  fail "apply"
}
log "applied in $(($(date +%s) - start))s"

secret_checks
check_server
smoke_check
waf_probe
custom_domain_check
second_plan_empty

do_destroy 1 1 || {
  grep -vF -f "$work/needles" "$work/destroy.txt" | tail -20 >&2 || true
  fail "destroy"
}
destroyed=true
assert_no_secret "$work/destroy.txt" "the destroy log"
log "destroyed"
post_destroy_checks || fail "post-destroy checks (see above)"
log "PASS"
