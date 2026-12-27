#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../.." && pwd)"
usage() {
  echo 'Usage: build_ios.sh <verify|archive|profile> [--env dev|pre|stable] [--build-number N] [--release-tag TAG] [--ios-update-url URL] [--export-options-plist FILE] [-v] [--dry-run]'
}
mode="${1:-}"
if [[ "$mode" == '--help' || "$mode" == '-h' ]]; then
  usage
  exit 0
fi
[[ "$mode" == verify || "$mode" == archive || "$mode" == profile ]] || { echo 'Expected verify, archive or profile' >&2; exit 64; }
shift
app_env=pre
release_tag="${RELEASE_TAG:-}"
ios_update_url="${IOS_UPDATE_URL:-}"
build_args=()
record_args=()
dry_run=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --env) [[ $# -ge 2 ]] || exit 64; app_env="$2"; shift 2 ;;
    --env=*) app_env="${1#*=}"; shift ;;
    --release-tag) [[ $# -ge 2 ]] || exit 64; release_tag="$2"; shift 2 ;;
    --release-tag=*) release_tag="${1#*=}"; shift ;;
    --ios-update-url) [[ $# -ge 2 ]] || exit 64; ios_update_url="$2"; shift 2 ;;
    --ios-update-url=*) ios_update_url="${1#*=}"; shift ;;
    --build-number|--export-options-plist)
      [[ $# -ge 2 && -n "$2" ]] || exit 64
      [[ "$1" != --export-options-plist ]] || record_args+=("--export-options-plist=$2")
      build_args+=("$1=$2"); shift 2 ;;
    --build-number=*) build_args+=("$1"); shift ;;
    --export-options-plist=*) record_args+=("$1"); build_args+=("$1"); shift ;;
    -v|--verbose) build_args+=(--verbose); shift ;;
    --dry-run) dry_run=true; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 64 ;;
  esac
done
case "$app_env" in dev|pre|stable) ;; *) echo 'Invalid application environment' >&2; exit 64 ;; esac
flutter_args=(build ios --release --no-codesign)
[[ "$mode" != archive ]] || flutter_args=(build ipa --release)
[[ "$mode" != profile ]] || flutter_args=(build ios --profile)
flutter_args+=(--dart-define-from-file=env.json ${build_args[@]+"${build_args[@]}"})
if "$dry_run"; then
  printf 'CA bundle: dart tool/ca_bundle.dart ensure --token <build lease>\n'
  printf 'Concord: bash concord/tools/ios/build.sh\n'
  printf 'APP_ENV=%s flutter' "$app_env"
  printf ' %q' "${flutter_args[@]}"
  printf '\n'
  printf 'Verify CA bundle: dart tool/ca_bundle.dart inspect <Runner.app>\n'
  exit 0
fi
[[ "$(uname -s)" == Darwin ]] || { echo 'iOS builds require macOS' >&2; exit 1; }
cd "$repo_root"
python3 - "$app_env" "$release_tag" "$ios_update_url" <<'PY'
import json
import re
import sys
from pathlib import Path

if re.search(r'^\s+build_assets:\s*false\b', Path('pubspec.yaml').read_text(), re.M):
    raise SystemExit('Restore build_assets: true before building iOS')
defines = {'APP_ENV': sys.argv[1]}
if sys.argv[2]:
    defines['RELEASE_TAG'] = sys.argv[2]
if sys.argv[3]:
    defines['IOS_UPDATE_URL'] = sys.argv[3]
Path('env.json').write_text(json.dumps(defines) + '\n')
PY
ca_lease="ios-build-$$-$(date +%s)"
restore_ca_bundle() {
  dart tool/ca_bundle.dart restore --token "$ca_lease" >/dev/null 2>&1 || true
}
trap restore_ca_bundle EXIT
dart tool/ca_bundle.dart ensure --token "$ca_lease"
bash concord/tools/ios/build.sh
flutter "${flutter_args[@]}"
app_path=build/ios/iphoneos/Runner.app
if [[ "$mode" == archive ]]; then
  archive_app=build/ios/archive/Runner.xcarchive/Products/Applications/Runner.app
  if [[ -d "$archive_app" ]]; then app_path="$archive_app"; fi
fi
dart tool/ca_bundle.dart inspect "$app_path"
if [[ "$mode" == archive ]]; then
  ipas=(build/ios/ipa/*.ipa)
  [[ "${#ipas[@]}" -eq 1 && -f "${ipas[0]}" ]] || { echo 'Expected exactly one IPA' >&2; exit 1; }
  dart tool/ca_bundle.dart inspect "${ipas[0]}"
fi
if [[ "$mode" != profile ]]; then
  python3 tool/distribution/release_tools.py record-ios --mode "$mode" ${record_args[@]+"${record_args[@]}"}
fi
