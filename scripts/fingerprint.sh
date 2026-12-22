cmd_fingerprint() {
    require_running "$SSHD_CTR"

    podman exec "$SSHD_CTR" sh -c \
        'for key in /etc/ssh/hostkeys/ssh_host_*_key.pub; do ssh-keygen -l -f "$key"; done'
}
