.DEFAULT_GOAL := help

-include .env

SSH_OPTIONS = -o ConnectTimeout=8 -o Port="$(GX10_SSH_PORT)"
GX10 = $(GX10_USER)@$(GX10_HOST)
DEPLOY_FILES = deploy/gx10/Dockerfile deploy/gx10/compose.yaml deploy/gx10/guard.py deploy/gx10/install.sh deploy/gx10/.dockerignore .env

.PHONY: help check-env build test install install-app install-client install-server deploy status logs load unload

help:
	@printf '%s\n' \
	  'make install         Install the Docker server over SSH and the LAN client app' \
	  'make deploy          Update the existing Docker server over SSH' \
	  'make install-server  Install/rebuild the server engine and models over SSH' \
	  'make install-client  Select the GX10 LAN endpoint and remove the old SSH tunnel' \
	  'make install-app     Build, install and restart /Applications/Vadic.app' \
	  'make load / unload   Load/unload the GPU service over SSH' \
	  'make status / logs   Inspect the remote Docker service' \
	  'make build / test    Build the app / run Swift tests' \
	  'Configure connection settings in the private, ignored .env (see .env.example).'

check-env:
	@test -f .env || { printf '%s\n' 'Missing .env: copy .env.example and set your connection details.'; exit 1; }
	@test -n "$(GX10_HOST)" -a -n "$(GX10_PORT)" -a -n "$(GX10_USER)" -a -n "$(GX10_SSH_PORT)" -a -n "$(GX10_DIR)" || { printf '%s\n' 'Set GX10_HOST, GX10_PORT, GX10_USER, GX10_SSH_PORT and GX10_DIR in .env.'; exit 1; }

build install-client install-server deploy status logs load unload: check-env

build:
	GX10_HOST="$(GX10_HOST)" GX10_PORT="$(GX10_PORT)" ./scripts/build-app.sh

test:
	swift test

install: install-server
	$(MAKE) install-client
	$(MAKE) install-app

install-app: build
	python3 scripts/install-app.py

install-client:
	python3 scripts/setup-gx10-client.py "$(GX10_HOST)" "$(GX10_PORT)"

install-server:
	ssh $(SSH_OPTIONS) "$(GX10)" "mkdir -p '$(GX10_DIR)'"
	scp $(SSH_OPTIONS) $(DEPLOY_FILES) "$(GX10):$(GX10_DIR)/"
	ssh $(SSH_OPTIONS) "$(GX10)" "cd '$(GX10_DIR)' && sh ./install.sh"

deploy:
	ssh $(SSH_OPTIONS) "$(GX10)" "test -x '$(GX10_DIR)/runtime/whisper-server' && test -s '$(GX10_DIR)/models/ggml-large-v3-turbo-q5_0.bin'"
	scp $(SSH_OPTIONS) $(DEPLOY_FILES) "$(GX10):$(GX10_DIR)/"
	ssh $(SSH_OPTIONS) "$(GX10)" "cd '$(GX10_DIR)' && docker compose build && docker compose up -d"

status:
	ssh $(SSH_OPTIONS) "$(GX10)" "cd '$(GX10_DIR)' && docker compose ps"

logs:
	ssh $(SSH_OPTIONS) "$(GX10)" "cd '$(GX10_DIR)' && docker compose logs --tail 50"

load:
	ssh $(SSH_OPTIONS) "$(GX10)" "cd '$(GX10_DIR)' && docker compose up -d"

unload:
	ssh $(SSH_OPTIONS) "$(GX10)" "cd '$(GX10_DIR)' && docker compose stop whisper"
