#!/usr/bin/env bash
# Canonical version validator: the one regex every caller shares.
#
# Usage: check-version.sh <version>
# Exit 0 when the version is valid, 1 when it is not.
#
# The suffix class is hyphen-inclusive (-[0-9A-Za-z.-]+): a superset of the
# old dot-only class, so 1.0.0-rc-1 is valid everywhere. Only bare versions
# are accepted; callers that receive a tag strip the leading "v" themselves.
set -euo pipefail

if [[ $# -ne 1 ]]; then
  exit 1
fi

if [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]]; then
  exit 0
fi

exit 1
