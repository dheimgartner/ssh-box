cmd_logs() {
    local target=sshd follow=()

    for arg in "$@"; do
        case "$arg" in
            -f|--follow)              follow=(-f) ;;
            sshd|tailscale|unit)      target=$arg ;;
            *) echo "Usage: sbox logs [sshd|tailscale|unit] [-f]" >&2; return 1 ;;
        esac
    done

    case "$target" in
        sshd)      podman logs "${follow[@]}" "$SSHD_CTR" ;;
        tailscale) podman logs "${follow[@]}" "$TS_CTR" ;;
        unit)      journalctl --user -u "$NAME" --no-pager "${follow[@]}" ;;
    esac
}
