SHELL = /bin/bash
.SHELLFLAGS = -o pipefail -e -c

export GOVERSION := $(shell go mod edit -json go.mod \
	| jq --raw-output ' \
		.Toolchain // .Go \
		| ltrimstr("go") \
		| split(".")[:2] \
		| join(".") \
	')
export GOCACHE ?= $(shell go env GOCACHE)
export PULL_REGISTRY := docker.io

SERVICE_NAME := interview-env-check

tab := $(shell printf '\t')

.PHONY: help
help: ## Print this help message
	@awk -F':.*## ' ' \
		/^[[:alpha:]_-]+:.*## / { \
			printf "\033[36m%s\033[0m\t%s\n", $$1, $$2 \
		} \
	' $(MAKEFILE_LIST) | column -s'$(tab)' -t

.PHONY: all
all: clean dep start ## Run setup sequence

.PHONY: dep
dep: ## Install code dependencies
	go mod tidy
	go mod vendor

.PHONY: start
start: ## Start / re-start service
	docker compose --profile service up --build --force-recreate --detach

.PHONY: stop
stop: ## Stop service
	docker compose --file compose.yml --profile service stop

pkg ?= ...

.PHONY: test
test: ## Run tests; limit to a specific package with pkg=<package>
	go tool gotestsum --format testname -- -count=1 ./$(pkg)

.PHONY: clean
clean: ## Clean up images and containers
	docker compose -p $(SERVICE_NAME) down --remove-orphans --volumes --rmi local 2>/dev/null || true

# ── Environment checks ──────────────────────────────────────────────

RESULT_FILE := /tmp/koho-env-check-results

# Shell helper functions sourced at the top of check recipes.
# Using double quotes so shell expansions in $$label work correctly.
define CHECK_HELPERS
pass() { printf '\033[32m  ✓ %s\033[0m\n' "$$1"; echo "PASS $$1" >> $(RESULT_FILE); }; \
fail() { printf '\033[31m  ✗ %s — %s\033[0m\n' "$$1" "$$2"; echo "FAIL $$1" >> $(RESULT_FILE); };
endef

.PHONY: check
check: ## Verify all environment dependencies
	@echo '══════════════════════════════════════════════'
	@echo '  KOHO Interview — Environment Check'
	@echo '══════════════════════════════════════════════'
	@echo ''
	@rm -f $(RESULT_FILE) && touch $(RESULT_FILE)
	@$(MAKE) --no-print-directory check-tools RESULT_FILE=$(RESULT_FILE)
	@$(MAKE) --no-print-directory check-port RESULT_FILE=$(RESULT_FILE)
	@$(MAKE) --no-print-directory check-build RESULT_FILE=$(RESULT_FILE)
	@$(MAKE) --no-print-directory check-service RESULT_FILE=$(RESULT_FILE)
	@$(MAKE) --no-print-directory check-tests RESULT_FILE=$(RESULT_FILE)
	@$(MAKE) --no-print-directory check-cleanup
	@$(MAKE) --no-print-directory check-summary RESULT_FILE=$(RESULT_FILE)

.PHONY: check-tools
check-tools:
	@echo '── Tool checks ──'
	@$(CHECK_HELPERS) \
	if command -v go >/dev/null 2>&1; then \
		minor=$$(go version | grep -oE 'go1\.([0-9]+)' | grep -oE '[0-9]+$$'); \
		if [ "$$minor" -ge 21 ] 2>/dev/null; then \
			pass "Go $$(go version | grep -oE 'go[0-9.]+') (1.25.x will be downloaded automatically)"; \
		else \
			fail "Go version" "need go1.21+, found $$(go version | grep -oE 'go[0-9.]+')"; \
		fi; \
	else \
		fail "Go" "not installed"; \
	fi
	@$(CHECK_HELPERS) \
	if docker info >/dev/null 2>&1; then \
		pass "Docker $$(docker --version | grep -oE '[0-9]+\.[0-9]+\.[0-9]+')"; \
	else \
		fail "Docker" "not installed or daemon not running"; \
	fi
	@$(CHECK_HELPERS) \
	if docker compose version >/dev/null 2>&1; then \
		pass "Docker Compose $$(docker compose version --short)"; \
	else \
		fail "Docker Compose" "docker compose v2 not available"; \
	fi
	@$(CHECK_HELPERS) \
	pass "Make $$(make --version | head -1 | grep -oE '[0-9]+\.[0-9.]+')"
	@$(CHECK_HELPERS) \
	if command -v jq >/dev/null 2>&1; then \
		pass "jq $$(jq --version 2>&1 | grep -oE '[0-9.]+' || echo installed)"; \
	else \
		fail "jq" "not installed"; \
	fi
	@$(CHECK_HELPERS) \
	if command -v git >/dev/null 2>&1; then \
		pass "git $$(git --version | grep -oE '[0-9]+\.[0-9]+\.[0-9]+')"; \
	else \
		fail "git" "not installed"; \
	fi
	@$(CHECK_HELPERS) \
	if command -v bash >/dev/null 2>&1; then \
		pass "bash $$(bash --version | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+')"; \
	else \
		fail "bash" "not installed"; \
	fi
	@$(CHECK_HELPERS) \
	if go tool gotestsum --version >/dev/null 2>&1; then \
		pass "gotestsum via go tool"; \
	else \
		fail "gotestsum" "go tool gotestsum failed — run go mod download"; \
	fi

.PHONY: check-port
check-port:
	@echo '── Port check ──'
	@$(CHECK_HELPERS) \
	if (lsof -i :8888 2>/dev/null || ss -tlnp 2>/dev/null | grep :8888) | grep -q LISTEN 2>/dev/null; then \
		fail "Port 8888" "already in use — run lsof -i :8888 to find the process"; \
	else \
		pass "Port 8888 is available"; \
	fi

.PHONY: check-build
check-build:
	@echo '── Docker build ──'
	@$(CHECK_HELPERS) \
	if $(MAKE) --no-print-directory dep >/dev/null 2>&1 && \
		docker compose --profile service build --quiet 2>&1; then \
		pass "Docker multi-stage build"; \
	else \
		fail "Docker build" "build failed — check Docker logs"; \
	fi

.PHONY: check-service
check-service:
	@echo '── Service startup ──'
	@$(CHECK_HELPERS) \
	$(MAKE) --no-print-directory start >/dev/null 2>&1; \
	attempts=0; \
	while [ $$attempts -lt 15 ]; do \
		if curl -sf http://localhost:8888/health >/dev/null 2>&1; then \
			pass "Service responds on localhost:8888"; \
			exit 0; \
		fi; \
		sleep 1; \
		attempts=$$((attempts + 1)); \
	done; \
	fail "Service startup" "no response on localhost:8888 after 15s"

.PHONY: check-tests
check-tests:
	@echo '── Integration tests ──'
	@$(CHECK_HELPERS) \
	if go tool gotestsum --format testname -- -count=1 ./tests/... 2>&1; then \
		pass "Integration tests pass"; \
	else \
		fail "Integration tests" "tests failed — see output above"; \
	fi

.PHONY: check-cleanup
check-cleanup:
	@$(MAKE) --no-print-directory clean >/dev/null 2>&1 || true

.PHONY: check-summary
check-summary:
	@echo ''
	@echo '══════════════════════════════════════════════'
	@fails=$$(grep -c '^FAIL' $(RESULT_FILE) 2>/dev/null) || fails=0; \
	passes=$$(grep -c '^PASS' $(RESULT_FILE) 2>/dev/null) || passes=0; \
	if [ "$$fails" -eq 0 ]; then \
		printf '\033[32m  All %s checks passed.\033[0m\n' "$$passes"; \
		echo '  Your environment is ready for the interview.'; \
	else \
		printf '\033[31m  %s check(s) failed out of %s.\033[0m\n' "$$fails" "$$((passes + fails))"; \
		echo '  See README.md for troubleshooting.'; \
		grep '^FAIL' $(RESULT_FILE) | sed 's/^FAIL /    ✗ /'; \
	fi
	@echo '══════════════════════════════════════════════'
	@echo ''
	@printf '\033[33m  Note:\033[0m Please also verify your coding assistant\n'
	@echo '  is working with this repo. See README.md for a'
	@echo '  quick exercise to confirm.'
	@rm -f $(RESULT_FILE)
