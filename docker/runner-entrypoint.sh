#!/usr/bin/env bash
set -Eeuo pipefail

# The initial process runs as root only to prepare bind/volume permissions.
# The GitHub runner and Cargo cache maintenance both run as the 'runner' user.
mkdir -p /runner-state "$CARGO_HOME/registry" "$CARGO_HOME/git"
chown -R runner:runner /runner-state
chown runner:runner "$CARGO_HOME" "$CARGO_HOME/registry" "$CARGO_HOME/git"
chmod 700 /runner-state
exec gosu runner /usr/local/bin/runner-service
