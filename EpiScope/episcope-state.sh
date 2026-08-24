#!/usr/bin/env bash
# episcope-hook v2 — Claude Code state-signal bridge for EpiScope.
#
# Records a state signal for the session that fired the hook, keyed by
# the CC session id (terminal-agnostic), read from the hook's stdin
# JSON. Consumers read ~/.claude/state — EpiScope's TerminalTracker
# turns the signals into badges, notifications and cc-states.json.
#
# Managed automatically by EpiScope (installed/updated on launch): the
# installer only overwrites this file while the marker in the first
# comment line is intact — a customised copy is left alone.
#
# Usage: episcope-state.sh thinking | needs_permission | done | error | idle

STATE="${1:-idle}"
STATE_DIR="$HOME/.claude/state"
# A private override exists solely for the bundled integration tests. Claude's
# settings never pass it, so hook input cannot redirect writes outside state/.
if [ "${2:-}" = "--state-dir" ] && [ -n "${3:-}" ]; then
  STATE_DIR="$3"
fi

# plutil is part of macOS, unlike jq or a PATH-provided Python. It parses JSON
# without evaluating any hook-controlled text in the shell.
SID=$(/usr/bin/plutil -extract session_id raw -o - - 2>/dev/null)
[ -z "$SID" ] && exit 0
# The id becomes a filename we write and delete — a real one is a uuid, so
# anything with a separator in it is not a session we should act on.
case "$SID" in *[!A-Za-z0-9._-]*) exit 0 ;; esac

/bin/mkdir -p "$STATE_DIR" 2>/dev/null
SIG="$STATE_DIR/sig-$SID"
ATTENDED="$STATE_DIR/attended-$SID"
umask 077

case "$STATE" in
  thinking|needs_permission|done|error)
    # A new active turn starts a fresh notification cycle. This is especially
    # important for Codex, whose process can own many turns without publishing
    # a separate busy status file.
    if [ "$STATE" = "thinking" ] || [ "$STATE" = "needs_permission" ]; then
      /bin/rm -f "$ATTENDED"
    fi
    # A direct redirect follows a planted sig-<sid> symlink and exposes an
    # empty/partial file between truncate and write. Publish a fresh private
    # inode with rename instead: readers see either the old or the new signal.
    TMP=$(/usr/bin/mktemp "$STATE_DIR/.episcope-sig.XXXXXX") || exit 0
    if ! printf '%s\n' "$STATE" > "$TMP"; then
      /bin/rm -f "$TMP"
      exit 0
    fi
    /bin/mv -f "$TMP" "$SIG" 2>/dev/null || /bin/rm -f "$TMP"
    ;;
  idle|*)
    /bin/rm -f "$SIG"
    ;;
esac
true
