#!/usr/bin/env fish

set HOST (cat /etc/hostname)

if tmux has-session -t monitor 2>/dev/null
    exit
end

sleep 0.1
tmux new-window 'btop'
tmux rename-window 'btop'

sleep 0.1
tmux new-window 'systemd-run --user --scope --slice=app.slice -- steam'
tmux rename-window 'steam'

if test "$HOST" = "office"
    sleep 0.1
    tmux new-window 'qpwgraph'
    tmux rename-window 'qpwgraph'
end

tmux rename-session monitor
