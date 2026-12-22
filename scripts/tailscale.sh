cmd_ts() {
    require_running "$TS_CTR"

    if [[ $# -eq 0 ]]; then
        set -- status
    fi

    local tty=()
    [[ -t 0 && -t 1 ]] && tty=(-it)

    podman exec "${tty[@]}" "$TS_CTR" tailscale "$@"
}
