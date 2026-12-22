cmd_shell() {
    require_running "$SSHD_CTR"

    local user=${1:-}
    if [[ -z "$user" ]]; then
        user=$(login_user)
    fi

    if [[ "$user" == "root" ]]; then
        podman exec -it "$SSHD_CTR" bash
    else
        podman exec -it -u "$user" -w "/home/$user" "$SSHD_CTR" bash -l
    fi
}
