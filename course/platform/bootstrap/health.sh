#!/usr/bin/env bash
# Platform health: is everything that is installed fine right now, and does every Agent answer?
#   1. every ArgoCD Application is Synced and Healthy
#   2. no pod is stuck: every pod is Running with all containers ready, or Succeeded
#   3. every Agent in the namespace kagent is Ready
#   4. a ping: every Agent gets one short turn, all at the same time, and must answer within the SLA
#      (a codeword to repeat; a workflow agent must produce a reply). No answer in time is a failure.
# On a terminal it shows a small dashboard while it runs; in a pipe or CI it prints plain lines.
# Either way the report is printed at the end, and the exit code is 0 only when nothing failed.
#
#   ./bootstrap/health.sh
#   CLUSTER=platform-e2e ./bootstrap/health.sh
#   AGENTS="hello k8s-agent" ./bootstrap/health.sh     # ping only these
#   SLA=60 ./bootstrap/health.sh                       # seconds one Agent has to answer (default 120)
#   PARALLEL=3 ./bootstrap/health.sh                   # at most 3 pings at the same time (default: all)
#   PING=0 ./bootstrap/health.sh                       # the three checks only, no model calls
#   ./bootstrap/health.sh --plain                      # plain lines on a terminal too
#
# A ping costs one model call per Agent (a workflow agent makes several).
# Needs Go (the version in tui/go.mod), kubectl and the pinned kagent CLI (task install-kagent).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
command -v go >/dev/null || { echo "error: go not found; install Go (lab L1.0)" >&2; exit 1; }
command -v kubectl >/dev/null || { echo "error: kubectl not found" >&2; exit 1; }

BIN_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/agent-platform-course"
mkdir -p "$BIN_DIR"
# go build is quick when nothing changed, so build every time: the binary always matches the source.
(cd "$ROOT/tui" && go build -mod=readonly -o "$BIN_DIR/platform-tui" .) || { echo "error: the TUI did not build" >&2; exit 1; }
PLATFORM_ROOT="$ROOT" exec "$BIN_DIR/platform-tui" health "$@"
