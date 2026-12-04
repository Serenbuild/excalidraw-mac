#!/bin/bash
# Removes app bundles from the LaunchServices database (Launchpad, "Open
# With"). Running an app registers it again, hence the calls after tests.
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
for app in "$@"; do
  "$LSREGISTER" -u "$app" >/dev/null 2>&1 || true
done
