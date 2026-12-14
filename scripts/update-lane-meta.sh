#!/usr/bin/env bash
#   update-lane-meta.sh LANE
set -euo pipefail

case "${1:?usage: update-lane-meta.sh LANE}" in
    servers)
        # pkgs/claude-code is installed on servers too, so it rides the server lane.
        claude_code=true
        claude_desktop=false
        title='Update server inputs'
        commit='Update server inputs and claude-code'
        switch_host=taragarmr
        ;;
    desktops)
        claude_code=false
        claude_desktop=true
        title='Update desktop inputs'
        commit='Update desktop inputs and claude-desktop'
        switch_host='one desktop'
        ;;
    *)
        echo "unknown lane: $1" >&2
        exit 1
        ;;
esac
printf 'claude_code=%s\nclaude_desktop=%s\ntitle=%s\ncommit=%s\nswitch_host=%s\n' "$claude_code" "$claude_desktop" "$title" "$commit" "$switch_host"
