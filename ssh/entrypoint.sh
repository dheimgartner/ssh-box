#!/bin/sh
# Generates SSH host keys on first start (kept in a volume so the server
# fingerprint stays stable), makes sure the home directory exists, then runs
# sshd in the foreground.
set -eu

HOSTKEY_DIR=/etc/ssh/hostkeys
USER_HOME="/home/${SSH_USER}"

mkdir -p "$HOSTKEY_DIR" /run/sshd
chmod 755 "$HOSTKEY_DIR"

if [ ! -f "$HOSTKEY_DIR/ssh_host_ed25519_key" ]; then
    echo "Generating ed25519 host key"
    ssh-keygen -q -t ed25519 -N '' -f "$HOSTKEY_DIR/ssh_host_ed25519_key"
fi
if [ ! -f "$HOSTKEY_DIR/ssh_host_rsa_key" ]; then
    echo "Generating rsa host key"
    ssh-keygen -q -t rsa -b 4096 -N '' -f "$HOSTKEY_DIR/ssh_host_rsa_key"
fi
chmod 600 "$HOSTKEY_DIR"/ssh_host_*_key

# /home is a volume. Podman normally seeds it from the image on first use; if
# it did not (or the username changed), create the home directory from skel.
if [ ! -d "$USER_HOME" ]; then
    echo "Creating $USER_HOME"
    mkdir -p "$USER_HOME"
    cp -a /etc/skel/. "$USER_HOME"/
    chown -R "${SSH_USER}:${SSH_USER}" "$USER_HOME"
    chmod 750 "$USER_HOME"
fi

echo "Host key fingerprints (compare on first connect):"
for key in "$HOSTKEY_DIR"/ssh_host_*_key.pub; do
    ssh-keygen -l -f "$key"
done

# Fail early with a clear message if the config is broken.
/usr/sbin/sshd -t

exec /usr/sbin/sshd -D -e
