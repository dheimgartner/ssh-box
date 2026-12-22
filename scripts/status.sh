cmd_status() {
    systemctl --user status "$NAME" --no-pager || true
    echo
    podman pod ps --filter name="^$NAME\$"
    echo
    podman ps -a --pod --filter pod="$NAME" \
        --format 'table {{.Names}}\t{{.Status}}\t{{.Image}}' 2>/dev/null || true
}
