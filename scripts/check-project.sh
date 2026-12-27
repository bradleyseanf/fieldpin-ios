#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if git ls-files | grep -Ei '(^|/)(xcuserdata|DerivedData|\.build|build|\.private)/|[.](p8|p12|key|pem|der|mobileprovision|cer|ipa|token|xcconfig|mov|heic|xcuserstate)$|(^|/)[.]env'; then
  echo 'Keep local credentials, clips and generated files out of the repository.'
  exit 1
fi
if git grep -IlE 'DEVELOPMENT_TEAM *= *[A-Z0-9]{10}|/Users/|BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY' -- Fieldpin Kit Fieldpin.xcodeproj project.yml; then
  echo 'Remove any machine-specific paths and signing overrides.'
  exit 1
fi
