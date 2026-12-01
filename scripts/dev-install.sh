#!/bin/sh
set -eu

project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
app_root="$project_root/dist/Cmdamn.app"
bundle_identifier=com.sagarsarkale.cmdamn

stop_cmdamn() {
    pids=$(pgrep -x Cmdamn 2>/dev/null || true)
    [ -z "$pids" ] || kill $pids

    attempts=0
    while pgrep -x Cmdamn >/dev/null 2>&1; do
        attempts=$((attempts + 1))
        if [ "$attempts" -ge 30 ]; then
            echo "Cmdamn did not quit cleanly. Stop it from Activity Monitor and run this command again." >&2
            exit 1
        fi
        sleep 0.1
    done
}

cd "$project_root"
stop_cmdamn
./scripts/build-local-app.sh

actual_requirement=$(codesign -d -r- "$app_root" 2>&1 | tail -n 1)
expected_requirement="designated => identifier \"$bundle_identifier\""
if [ "$actual_requirement" != "$expected_requirement" ]; then
    echo "Unexpected signing requirement: $actual_requirement" >&2
    exit 1
fi

open -na "$app_root"
sleep 0.5

process_count=$(pgrep -x Cmdamn | wc -l | tr -d ' ')
if [ "$process_count" != "1" ]; then
    echo "Expected one Cmdamn process, found $process_count." >&2
    exit 1
fi

echo
echo "Cmdamn is rebuilt, verified, and running as one process."
echo "Signing requirement: $expected_requirement"
echo
echo "ONE-TIME STEP only when first adopting this signing identity:"
echo "1. Open System Settings > Privacy & Security > Device Control and Data Access."
echo "2. Remove the old Cmdamn entry, add $app_root, and enable it."
echo "3. Restart Cmdamn once. If Cmdamn is already approved and working, skip these steps."
