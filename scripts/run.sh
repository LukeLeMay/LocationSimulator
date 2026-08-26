#!/usr/bin/env bash
# Starts, stops, or checks the Mac helper.
#
#   scripts/run.sh          start the helper (default)
#   scripts/run.sh stop     stop it, returning the iPhone to its real location
#   scripts/run.sh status   is it running?
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

APP="build/HelperDD/Build/Products/Debug/LocationSimulatorHelper.app"
PROCESS="LocationSimulatorHelper"

BOLD=$'\033[1m'; DIM=$'\033[2m'; GREEN=$'\033[32m'; RED=$'\033[31m'; RESET=$'\033[0m'

is_running() { pgrep -x "$PROCESS" >/dev/null 2>&1; }

case "${1:-start}" in
  start)
    if is_running; then
      echo "${GREEN}Already running.${RESET} Look for the location arrow in your menu bar."
      exit 0
    fi
    if [[ ! -d "$APP" ]]; then
      echo "${RED}error:${RESET} the helper has not been built yet." >&2
      echo "       Run: scripts/setup.sh" >&2
      exit 1
    fi
    open "$APP"

    # `open` returns immediately, so confirm the helper actually came up rather than
    # reporting success for a process that crashed on launch.
    for _ in $(seq 1 20); do
      is_running && break
      sleep 0.5
    done

    if is_running; then
      echo "${GREEN}${BOLD}Helper running.${RESET} Look for the location arrow in your menu bar."
      echo "${DIM}It brings up a device session in the background so your first Set Location is fast.${RESET}"
    else
      echo "${RED}error:${RESET} the helper did not start." >&2
      echo "       Try opening it directly to see why: open $APP" >&2
      exit 1
    fi
    ;;

  stop)
    if ! is_running; then
      echo "Not running."
      exit 0
    fi
    # SIGTERM, not SIGKILL: the helper catches it and ends the device session, which is what
    # returns the iPhone to its real location. SIGKILL cannot be caught and would orphan it.
    pkill -x "$PROCESS"
    for _ in $(seq 1 20); do
      is_running || break
      sleep 0.5
    done
    if is_running; then
      echo "${RED}error:${RESET} the helper did not stop." >&2
      exit 1
    fi

    # The helper exits before xcodebuild has finished tearing the session down, and it is that
    # session ending — not the helper exiting — that returns the phone to its real location.
    # Wait for it, rather than claiming something that is not true yet.
    for _ in $(seq 1 30); do
      pgrep -f "xcodebuild test-without-building" >/dev/null 2>&1 || break
      sleep 0.5
    done

    if pgrep -f "xcodebuild test-without-building" >/dev/null 2>&1; then
      echo "${RED}warning:${RESET} the helper stopped but a device session is still running." >&2
      echo "         Your iPhone may still be simulating a location. Clear it with:" >&2
      echo "           pkill -f 'xcodebuild test-without-building'" >&2
      exit 1
    fi
    echo "${GREEN}Stopped.${RESET} Your iPhone is back on its real location."
    ;;

  status)
    if is_running; then
      echo "${GREEN}Running${RESET} (pid $(pgrep -x "$PROCESS" | head -1))"
      if pgrep -f "xcodebuild test-without-building" >/dev/null 2>&1; then
        echo "Device session: ${GREEN}active${RESET}"
      else
        echo "Device session: ${DIM}not active${RESET} — it starts when the helper finds the iPhone."
      fi
    else
      echo "Not running."
    fi
    ;;

  *)
    echo "usage: scripts/run.sh [start|stop|status]" >&2
    exit 1
    ;;
esac
