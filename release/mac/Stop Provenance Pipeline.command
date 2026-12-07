#!/bin/bash
# Backs up your record, then stops Provenance Pipeline (Stage 5a): support/launcher.sh says how.
exec /bin/bash "$(dirname "$0")/support/launcher.sh" stop
