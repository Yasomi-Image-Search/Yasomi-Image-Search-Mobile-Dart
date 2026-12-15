#!/usr/bin/env bash
# Hosted test app only: copy known public UI/workflow evidence before uninstall.
set -u
serial="${1:-emulator-5554}"
package=org.yasomi.yasomi_mobile
sources=(android-home.png android-collections.png workflow/workflow.json workflow/screenshots/android-home.png workflow/screenshots/android-search.png workflow/screenshots/android-viewer.png android-memory-trim.json)
destinations=(docs/ci-screenshots/android-home.png docs/ci-screenshots/android-collections.png docs/benchmarks/android-debug-workflow.json docs/benchmarks/screenshots/android-home.png docs/benchmarks/screenshots/android-search.png docs/benchmarks/screenshots/android-viewer.png docs/android-memory-trim.json)
for destination in "${destinations[@]}"; do rm -f "$destination"; done
while true; do
  for index in "${!sources[@]}"; do
    destination="${destinations[$index]}"
    if [ -f "$destination" ]; then continue; fi
    mkdir -p "$(dirname "$destination")"
    if ! adb -s "$serial" shell run-as "$package" test -f "/data/user/0/$package/app_flutter/${sources[$index]}" >/dev/null 2>&1; then continue; fi
    if adb -s "$serial" exec-out run-as "$package" cat "/data/user/0/$package/app_flutter/${sources[$index]}" > "$destination.part" 2>/dev/null; then
      kind=png
      if [[ "$destination" == *.json ]]; then kind=json; fi
      if [[ "$destination" == *android-memory-trim.json ]]; then kind=trim; fi
      if python tools/verify_android_evidence.py --single "$kind" "$destination.part" >/dev/null 2>&1; then
        mv "$destination.part" "$destination"
      else
        rm -f "$destination.part"
      fi
    else
      rm -f "$destination.part"
    fi
  done
  sleep 0.5
done
