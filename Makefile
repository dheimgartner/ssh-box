# ssh-box: build, install and remove the rootless Podman pod + Quadlet unit.
#
#   make install        build image, create secret (prompts if missing),
#                       install Quadlet unit, start it, enable linger,
#                       install the 'sbox' CLI
#   make uninstall      stop the service, remove the Quadlet files and the CLI
#                       (keeps volumes, secret and image)
#   make purge          uninstall + delete secret, volumes and image
#                       (destroys Tailscale identity, host keys and /home!)
#   make install-cli    only install the 'sbox' CLI
#   make uninstall-cli  only remove the 'sbox' CLI
#
# Overridable: make install USERNAME=alice PREFIX=$HOME/.local

SHELL := /bin/bash

NAME        := ssh-box
IMAGE       ?= localhost/$(NAME):latest
USERNAME    ?= me
SECRET      := $(NAME)-tailscale
VOLUMES     := $(NAME)-ts-state $(NAME)-hostkeys $(NAME)-home
QUADLET_DIR ?= $(HOME)/.config/containers/systemd

# sbox CLI (rootless: installed per user, no sudo)
PREFIX      ?= $(HOME)/.local
BINDIR      := $(PREFIX)/bin
LIBDIR      := $(PREFIX)/lib/$(NAME)

.PHONY: install uninstall purge build secret install-cli uninstall-cli

install: build secret install-cli
	mkdir -p "$(QUADLET_DIR)"
	install -m 644 quadlet/$(NAME).kube "$(QUADLET_DIR)/$(NAME).kube"
	install -m 644 pod.yaml "$(QUADLET_DIR)/$(NAME).yaml"
	systemctl --user daemon-reload
	systemctl --user restart $(NAME)
	loginctl enable-linger "$$USER"
	@echo
	@echo "Installed. Check with: systemctl --user status $(NAME)"
	@echo "                       podman logs $(NAME)-tailscale"
	@echo "                       sbox status"

install-cli:
	install -d "$(LIBDIR)/scripts" "$(BINDIR)"
	install -m 755 sbox "$(LIBDIR)/sbox"
	install -m 644 scripts/*.sh "$(LIBDIR)/scripts/"
	ln -sf "$(LIBDIR)/sbox" "$(BINDIR)/sbox"
	@case ":$$PATH:" in *":$(BINDIR):"*) ;; \
	  *) echo "Note: $(BINDIR) is not in your PATH.";; esac

uninstall-cli:
	rm -f "$(BINDIR)/sbox"
	rm -rf "$(LIBDIR)"

build:
	@test -f ssh/authorized_keys || { \
	  echo "ssh/authorized_keys is missing."; \
	  echo "Create it from ssh/authorized_keys.example (see README step 2)."; \
	  exit 1; }
	podman build --build-arg USERNAME=$(USERNAME) -t $(IMAGE) ssh/

# Creates the Tailscale auth key secret in the Kubernetes format that
# 'podman kube play' expects. Skipped if it already exists.
secret:
	@if podman secret exists $(SECRET); then \
	  echo "Secret $(SECRET) already exists, skipping."; \
	else \
	  read -rsp 'Tailscale auth key: ' key; echo; \
	  test -n "$$key" || { echo "No key entered."; exit 1; }; \
	  printf 'apiVersion: v1\nkind: Secret\nmetadata:\n  name: %s\ndata:\n  authkey: %s\n' \
	    "$(SECRET)" "$$(printf %s "$$key" | base64 -w0)" \
	    | podman kube play /dev/stdin >/dev/null; \
	  podman secret exists $(SECRET) && echo "Secret $(SECRET) created."; \
	fi

uninstall: uninstall-cli
	-systemctl --user stop $(NAME)
	rm -f "$(QUADLET_DIR)/$(NAME).kube" "$(QUADLET_DIR)/$(NAME).yaml"
	systemctl --user daemon-reload
	@# In case the pod was also started by hand with 'podman kube play'
	-@podman pod exists $(NAME) && podman kube down pod.yaml
	@echo
	@echo "Uninstalled. Volumes, secret and image were kept."
	@echo "Run 'make purge' to delete them as well."

purge: uninstall
	@read -rp 'Delete secret, volumes ($(VOLUMES)) and image? This destroys /home. [y/N] ' ans; \
	  [[ "$$ans" == [yY] ]] || { echo "Aborted."; exit 1; }
	-podman secret rm $(SECRET)
	-podman volume rm $(VOLUMES)
	-podman image rm $(IMAGE)
	@echo
	@echo "Purged. Remove the '$(NAME)' machine in the Tailscale admin console too."
