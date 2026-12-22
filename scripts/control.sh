cmd_start() {
    systemctl --user start "$NAME"
    echo "Started $NAME."
}

cmd_stop() {
    systemctl --user stop "$NAME"
    echo "Stopped $NAME."
}

cmd_restart() {
    systemctl --user restart "$NAME"
    echo "Restarted $NAME."
}
