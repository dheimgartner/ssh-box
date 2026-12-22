# ssh-box: an Ubuntu SSH container you can reach from anywhere

A rootless Podman pod that runs an Ubuntu 24.04 OpenSSH server and makes it
reachable from outside your home network through [Tailscale](https://tailscale.com),
without opening any ports on your router.

```
 Your laptop/phone (Tailscale client)
        │  ssh me@ssh-box
        │  WireGuard-encrypted; direct, or via a DERP relay if NAT blocks direct
        ▼
 ┌─ Ubuntu host (Podman only, rootless, no published ports) ───────────┐
 │  ┌─ Pod "ssh-box" (shared network namespace) ────────────────────┐  │
 │  │  [tailscale] sidecar                 [sshd] Ubuntu 24.04      │  │
 │  │  userspace networking mode    ───▶   listens on :22           │  │
 │  │  joins tailnet as "ssh-box"   (localhost)  key-only auth      │  │
 │  └────────────────────────────────────────────────────────────────┘  │
 │  Volumes: ssh-box-ts-state  → Tailscale identity                    │
 │           ssh-box-hostkeys  → SSH host keys (stable fingerprint)    │
 │           ssh-box-home      → /home (your files survive rebuilds)   │
 │  systemd --user (Quadlet) + linger → starts on boot                │
 └──────────────────────────────────────────────────────────────────────┘
```

**Security model**

- Nothing is exposed to the internet: no port forwarding, no published host ports.
- To log in you need to be a device on your tailnet **and** hold an authorized SSH key.
- Password and root logins are disabled.
- Everything runs rootless, without extra capabilities or `/dev/net/tun`.

## Repository layout

```
.
├── README.md
├── Makefile                    # install / uninstall / purge shortcuts
├── sbox                        # CLI entry point for day-to-day operations
├── scripts/                    # sbox subcommands (one cmd_* function per file)
├── pod.yaml                    # pod definition: tailscale + sshd, volumes, secret
├── quadlet/
│   └── ssh-box.kube            # systemd (Quadlet) unit that runs pod.yaml
└── ssh/
    ├── Containerfile           # Ubuntu 24.04 + openssh-server + sudo user
    ├── entrypoint.sh           # creates host keys if missing, runs sshd
    ├── hardening.conf          # sshd settings (key-only, no root)
    └── authorized_keys.example # template for your public keys
```

## Quick start with `make`

The Makefile automates the manual steps below (after completing the
[prerequisites](#prerequisites), installing Podman and creating
`ssh/authorized_keys`, i.e. steps 1–2):

| Command | What it does |
|---|---|
| `make install` | Builds the image, prompts for the Tailscale auth key if the secret doesn't exist yet, installs the Quadlet unit, (re)starts `ssh-box`, enables linger and installs the [`sbox` CLI](#the-sbox-cli). |
| `make uninstall` | Stops the service and removes the Quadlet files and the `sbox` CLI. Keeps volumes, secret and image. |
| `make purge` | `uninstall` plus deletes the secret, volumes and image (asks for confirmation; destroys `/home` and the Tailscale identity). |
| `make install-cli` / `make uninstall-cli` | Only install or remove the `sbox` CLI. |

Use a different login user with `make install USERNAME=alice`. Re-run
`make install` after editing `ssh/authorized_keys` or `pod.yaml`.
You still need to disable key expiry in the Tailscale admin console (see step 6).

## Prerequisites

- An Ubuntu host (22.04 or newer; tested target is 24.04) with a normal user account.
- Podman 4.4 or newer (Ubuntu 24.04 ships 4.9). Check with `podman --version`.
- A free [Tailscale account](https://login.tailscale.com/start).
- The Tailscale app on every device you want to connect **from**
  (Linux, macOS, Windows, iOS, Android).
- An SSH key pair on those devices (`ssh-keygen -t ed25519` if you have none).

## Setup

All commands run on the Ubuntu host as your normal user (no `sudo` except for
installing packages), from the root of this repository.

### 1. Install Podman

```bash
sudo apt update
sudo apt install -y podman
podman --version
```

### 2. Add your public key(s)

```bash
cp ssh/authorized_keys.example ssh/authorized_keys
nano ssh/authorized_keys
```

Replace the example line with the contents of `~/.ssh/id_ed25519.pub` (or
similar) from each device you will connect from, one key per line.
`ssh/authorized_keys` is git-ignored.

### 3. Build the image

```bash
podman build -t localhost/ssh-box:latest ssh/
```

The login user is called `me`. To use a different name:

```bash
podman build --build-arg USERNAME=alice -t localhost/ssh-box:latest ssh/
```

### 4. (Optional) Test SSH locally, without Tailscale

```bash
podman run --rm -d --name ssh-test -p 127.0.0.1:2222:22 localhost/ssh-box:latest
ssh -p 2222 me@127.0.0.1
podman stop ssh-test
```

This is only a smoke test. It uses throwaway storage, so its host key
differs from the real one (you may need `ssh-keygen -R '[127.0.0.1]:2222'`
before running it again).

### 5. Create a Tailscale auth key and store it as a Podman secret

1. Open the Tailscale admin console → **Settings → Keys → Generate auth key**.
   - Leave **Reusable** off and **Ephemeral** off (the node should persist).
   - Optionally add a tag such as `tag:ssh-box` (see [Access rules](#access-rules-acls)).
2. Store it as a Podman secret. `podman kube play` reads secrets in Kubernetes
   format, so the key is wrapped in a small Secret manifest:

```bash
read -rsp 'Tailscale auth key: ' TS_KEY; echo
podman kube play /dev/stdin <<EOF
apiVersion: v1
kind: Secret
metadata:
  name: ssh-box-tailscale
data:
  authkey: $(printf %s "$TS_KEY" | base64 -w0)
EOF
unset TS_KEY
podman secret ls   # should list ssh-box-tailscale
```

The auth key is only used for the first login. After that the node identity is
kept in the `ssh-box-ts-state` volume, so it doesn't matter when the key expires.

### 6. Start the pod by hand and connect

```bash
podman kube play pod.yaml
podman pod ps
podman logs ssh-box-tailscale     # look for a successful login
podman logs ssh-box-sshd          # shows the host key fingerprints
```

The machine `ssh-box` should now appear in the Tailscale admin console.

**Disable key expiry for it** (admin console → Machines → `ssh-box` → ⋯ →
*Disable key expiry*). Otherwise it drops off your tailnet after the default
expiry period (180 days) until it is re-authenticated. Tagged machines have
key expiry disabled by default.

From another device on your tailnet:

```bash
ssh me@ssh-box
```

On first connect, compare the fingerprint SSH shows with the one in
`podman logs ssh-box-sshd`. If the name `ssh-box` doesn't resolve, MagicDNS
is off; use the `100.x.y.z` address from `tailscale status` instead.

Optional `~/.ssh/config` entry on your client:

```
Host ssh-box
    HostName ssh-box
    User me
```

Once it works, stop the manual run before handing it over to systemd:

```bash
podman kube down pod.yaml
```

`kube down` leaves the volumes in place, so the Tailscale identity, host keys
and home directory carry over.

### 7. Start on boot with systemd (Quadlet)

```bash
mkdir -p ~/.config/containers/systemd
cp quadlet/ssh-box.kube ~/.config/containers/systemd/
cp pod.yaml ~/.config/containers/systemd/ssh-box.yaml
systemctl --user daemon-reload
systemctl --user start ssh-box
systemctl --user status ssh-box

# Keep your user services running without you being logged in, and start them at boot
loginctl enable-linger "$USER"
```

Quadlet generates the `ssh-box.service` unit from `ssh-box.kube`; there is no
need for `systemctl enable`, because the `[Install]` section already takes care of it.

If you change `pod.yaml` later, copy it again and run
`systemctl --user daemon-reload && systemctl --user restart ssh-box`.

## Day-to-day operations

| Task | `sbox` | Plain command |
|---|---|---|
| Status | `sbox status` | `systemctl --user status ssh-box` |
| Logs | `sbox logs [sshd\|tailscale\|unit] [-f]` | `journalctl --user -u ssh-box -f` or `podman logs ssh-box-sshd` |
| Tailscale status | `sbox ts` | `podman exec ssh-box-tailscale tailscale status` |
| Shell without SSH | `sbox shell` (`sbox shell root` for root) | `podman exec -it -u me ssh-box-sshd bash` |
| Host key fingerprints | `sbox fingerprint` | `podman logs ssh-box-sshd` |
| Start / Restart / Stop | `sbox start` / `sbox restart` / `sbox stop` | `systemctl --user start\|restart\|stop ssh-box` |

### The `sbox` CLI

`make install` (or `make install-cli` on its own) copies `sbox` and
`scripts/` to `~/.local/lib/ssh-box/` and links `~/.local/bin/sbox` to it.
`~/.local/bin` is on the `PATH` of a default Ubuntu login shell; use
`make install PREFIX=/some/where` to put it somewhere else. Run `sbox help` for
all commands.

`sbox` only handles runtime work. Rebuilding the image (new keys, changed
`pod.yaml`, updates) stays with `make install`. `sbox ts` passes any arguments
on to `tailscale` in the sidecar, e.g. `sbox ts ip` or `sbox ts netcheck`.

To add a command, create `scripts/<name>.sh` with a `cmd_<name>()` function,
then `source` it and add it to `usage()` and the `case` block in `sbox`.

### Change authorized keys

Edit `ssh/authorized_keys`, then rebuild and restart:

```bash
podman build -t localhost/ssh-box:latest ssh/
systemctl --user restart ssh-box
```

Alternatively, add keys to `~/.ssh/authorized_keys` inside the container. That
file lives on the home volume and needs no rebuild.

### Install software permanently

Packages installed with `apt` inside the running container are lost when the
container is recreated (restart of the unit, rebuild, update). Only `/home`
persists. For permanent packages, add them to the `apt-get install` line in
`ssh/Containerfile` and rebuild.

### Update the images

```bash
podman pull docker.io/tailscale/tailscale:stable
podman build --pull -t localhost/ssh-box:latest ssh/
systemctl --user restart ssh-box
podman image prune -f
```

### Uninstall

```bash
systemctl --user stop ssh-box
rm ~/.config/containers/systemd/ssh-box.kube ~/.config/containers/systemd/ssh-box.yaml
systemctl --user daemon-reload
podman secret rm ssh-box-tailscale
# Deletes the Tailscale identity, host keys and home directory:
podman volume rm ssh-box-ts-state ssh-box-hostkeys ssh-box-home
```

Then remove the `ssh-box` machine in the Tailscale admin console.

## Optional hardening

### Access rules (ACLs)

By default, every device in your tailnet can reach every other device. To allow
only SSH to `ssh-box`, tag it and restrict access in the admin console under
**Access controls**:

1. Allow yourself to use the tag, and grant access to port 22 only:

   ```json
   {
     "tagOwners": {
       "tag:ssh-box": ["autogroup:admin"]
     },
     "grants": [
       {
         "src": ["autogroup:member"],
         "dst": ["tag:ssh-box"],
         "ip":  ["tcp:22"]
       }
     ]
   }
   ```

   Remove the default "allow everything" rule, or the restriction has no effect.
   Keep any other rules you need for your other devices.

2. Apply the tag to the machine: either generate the auth key with `tag:ssh-box`
   pre-selected (before the first start), or set it later in the admin console
   (Machines → `ssh-box` → ⋯ → *Edit ACL tags*). You can also set
   `TS_EXTRA_ARGS` to `--advertise-tags=tag:ssh-box` in `pod.yaml`.

### Tailnet Lock

[Tailnet Lock](https://tailscale.com/kb/1226/tailnet-lock) makes your own
devices sign every new node, so even Tailscale's coordination server can't add
a machine to your tailnet. Enable it from a trusted device with
`tailscale lock init`, then sign `ssh-box` when it first joins (the admin
console shows the exact `tailscale lock sign ...` command).

### Rotating the auth key

The auth key is only needed when the node has no saved identity (first start,
or after deleting the `ssh-box-ts-state` volume). To replace it:

```bash
podman secret rm ssh-box-tailscale
# then repeat step 5
```

You can revoke used auth keys in the admin console at any time; this doesn't
log out machines that already joined.

## Troubleshooting

**`ssh-box` doesn't appear in the Tailscale admin console.**
Check `podman logs ssh-box-tailscale`. Common causes: invalid or expired auth
key (fix the secret, then `podman volume rm ssh-box-ts-state` and start again),
or no outbound internet from the host.

**`podman kube play` complains about the secret.**
Make sure `podman secret ls` lists `ssh-box-tailscale`, created as shown in
step 5. A secret created with plain `podman secret create` is not in the
format `kube play` expects for `secretKeyRef`.

**`Permission denied (publickey)`.**
The key you're using isn't in `ssh/authorized_keys` (rebuild after editing!),
or you're logging in with the wrong user name. Run `ssh -v me@ssh-box` to see
which keys are offered, and check `podman logs ssh-box-sshd`.

**`REMOTE HOST IDENTIFICATION HAS CHANGED`.**
Expected only if you deleted the `ssh-box-hostkeys` volume. Verify the new
fingerprint in `podman logs ssh-box-sshd`, then `ssh-keygen -R ssh-box`.

**The pod is gone after logging out / rebooting.**
Run `loginctl enable-linger "$USER"` and check
`systemctl --user status ssh-box`. If the unit isn't found, check that Quadlet
can parse the file: `/usr/libexec/podman/quadlet -dryrun -user`.

**The connection works, but is slow.**
`podman exec ssh-box-tailscale tailscale status` shows whether a peer is
connected directly or `relay "..."`. Relayed connections work but are slower.
Direct connections usually need UDP to be allowed out of both networks.

## Notes and limitations

- This is a container, not a VM. It shares the host kernel, and there is no
  systemd inside, so `systemctl` and services like Docker-in-Docker won't work
  as on a normal Ubuntu machine.
- The container can reach the internet (through the host) but not other
  tailnet devices, because Tailscale runs in userspace mode. Inbound SSH from
  the tailnet is all this setup is for.
- Ubuntu container images are minimized (no man pages, etc.). Add the
  `unminimize` package and run `yes | unminimize` in the Containerfile if you
  want the full experience.
