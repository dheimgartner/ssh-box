# Shared names and helpers. Must match pod.yaml and the Makefile.
NAME=ssh-box
SSHD_CTR="$NAME-sshd"
TS_CTR="$NAME-tailscale"

# Fail with a hint if the given container is not running.
require_running() {
    local ctr=$1 state
    state=$(podman container inspect "$ctr" --format '{{.State.Status}}' 2>/dev/null || true)
    if [[ "$state" != "running" ]]; then
        echo "Error: container '$ctr' is not running (state: ${state:-not found})." >&2
        echo "Start it with: sbox start" >&2
        return 1
    fi
}

# Login user baked into the image (ENV SSH_USER in ssh/Containerfile).
login_user() {
    podman exec "$SSHD_CTR" printenv SSH_USER
}
