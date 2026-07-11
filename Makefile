.PHONY: help install repair uninstall start stop restart status update \
	user-add user-del users links ports doctor logs clean

COMPOSE_FILE = docker-compose.yml
SCRIPT_DIR = scripts
DOCKER_COMPOSE := $(shell command -v docker-compose 2> /dev/null || echo "docker compose")

.DEFAULT_GOAL := help

help: ## Show available commands
	@grep -E '^[a-zA-Z0-9_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "  %-16s %s\n", $$1, $$2}'

install: ## Full idempotent install
	@bash $(SCRIPT_DIR)/install.sh

repair: ## Repair config and services
	@bash $(SCRIPT_DIR)/repair.sh

uninstall: ## Stop and remove deployment
	@bash $(SCRIPT_DIR)/uninstall.sh

start: ## Start all TSS services
	@$(DOCKER_COMPOSE) -f $(COMPOSE_FILE) up -d

stop: ## Stop all TSS services
	@$(DOCKER_COMPOSE) -f $(COMPOSE_FILE) down

restart: ## Restart all TSS services
	@$(DOCKER_COMPOSE) -f $(COMPOSE_FILE) restart

status: ## Show service status
	@$(DOCKER_COMPOSE) -f $(COMPOSE_FILE) ps

update: ## Pull latest Docker images
	@$(DOCKER_COMPOSE) -f $(COMPOSE_FILE) pull

user-add: ## Add user (NAME=etochto [SS=1] [PROTOCOL=shadowsocks])
	@if [ -z "$(NAME)" ]; then echo "NAME= required"; exit 1; fi
	@NAME="$(NAME)" SS="$(SS)" PROTOCOL="$(PROTOCOL)" bash $(SCRIPT_DIR)/users.sh add

user-del: ## Remove user (NAME=etochto)
	@if [ -z "$(NAME)" ]; then echo "NAME= required"; exit 1; fi
	@NAME="$(NAME)" bash $(SCRIPT_DIR)/users.sh del

users: ## List all users
	@bash $(SCRIPT_DIR)/users.sh list

links: ## Show connection links (NAME=etochto)
	@if [ -z "$(NAME)" ]; then echo "NAME= required"; exit 1; fi
	@NAME="$(NAME)" bash $(SCRIPT_DIR)/users.sh links

ports: ## Show/set ports (ACTION=show|set|firewall PROTOCOL= PORT=)
	@bash $(SCRIPT_DIR)/ports.sh $${ACTION:-show}

doctor: ## Check system health
	@bash $(SCRIPT_DIR)/doctor.sh

logs: ## Follow service logs (SERVICE=xray)
	@$(DOCKER_COMPOSE) -f $(COMPOSE_FILE) logs -f $(SERVICE)

clean: ## Wipe config/data (CONFIRM=yes)
	@if [ "$(CONFIRM)" != "yes" ]; then echo "Set CONFIRM=yes to wipe config/data"; exit 1; fi
	@$(DOCKER_COMPOSE) -f $(COMPOSE_FILE) down -v
	@rm -rf config/* data/*
