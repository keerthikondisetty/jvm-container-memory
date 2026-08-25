SHELL := /usr/bin/env bash
.SHELLFLAGS := -eu -o pipefail -c
.DEFAULT_GOAL := help

MVN_LOCAL := $(shell command -v mvn 2>/dev/null)
ifeq ($(MVN_LOCAL),)
  MVN := docker run --rm -v "$(CURDIR)":/w -w /w -v m2-cache:/root/.m2 maven:3.9-eclipse-temurin-21 mvn
else
  MVN := mvn
endif

.PHONY: help
help: ## Show this help
	@grep -hE '^[a-zA-Z_.-]+:.*?## ' $(MAKEFILE_LIST) \
		| awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-10s\033[0m %s\n", $$1, $$2}'

.PHONY: demo
demo: image ## Reproduce the OOMKill, then fix it
	@./scripts/demo.sh

.PHONY: image
image: ## Build the demo image
	@docker build -q -t jvm-heap-demo:local . >/dev/null && echo "built jvm-heap-demo:local"

.PHONY: test
test: ## Unit tests
	@$(MVN) -B test

.PHONY: report
report: image ## What the JVM sees under a 256Mi limit
	@docker run --rm --memory=256m jvm-heap-demo:local report

.PHONY: clean
clean:
	@rm -rf target
	@docker rmi jvm-heap-demo:local >/dev/null 2>&1 || true
	@echo clean
