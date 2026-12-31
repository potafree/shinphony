#!/bin/sh
# Host check of the delivered-notification facts extractor (B10). macOS only.
set -eu
cd "$(dirname "$0")/.."
D="$(mktemp -d "${TMPDIR:-/tmp}/delivered-facts.XXXXXX")"
trap 'rm -rf "${D:?}"' EXIT
swiftc -parse-as-library -o "$D/check" \
  native-ios/Packages/ShinShared/Sources/ShinShared/Shared/PrivateNotificationShared.swift \
  native-ios/Extensions/NotificationService/Tests/delivered_facts.swift
"$D/check"
