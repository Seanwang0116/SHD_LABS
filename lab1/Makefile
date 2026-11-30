# Lab 1 shortcuts (run from this folder; needs Docker and make on your computer: make runs here and
# starts the container). On Windows, run make in a WSL 2 (Ubuntu) terminal with Docker Desktop's WSL
# integration on (see Lab 0). Each target runs one TA script in the soc-build container. The
# scripts take no arguments; LAT and LATS are fixed.
# The result is the Overall line at the end of each report (make itself always returns 0).
#
#   make poc                     run_poc.sh on the original core (Part 1)
#   make poc  DEFENSE=flush      run_poc.sh on defenses/flush/ (also asid)
#   make perf DEFENSE=flush      run_perf.sh on defenses/flush/ (also asid)
#   make clean                   delete Platform/build
#
# Optional: JOBS=<n> (simulations in parallel), NO_COLOR=1.

COMPOSE  := docker compose run --rm
# no "Network/Container Creating" progress lines in the output (older compose ignores the variable)
export COMPOSE_PROGRESS := quiet
ENVS      = $(if $(DEFENSE),-e DEFENSE=$(DEFENSE)) $(if $(JOBS),-e JOBS=$(JOBS)) $(if $(NO_COLOR),-e NO_COLOR=1)

.PHONY: help poc perf clean

help:
	@sed -n 's/^#   make/  make/p' Makefile

poc:
	@$(COMPOSE) $(ENVS) sim bash sim/poc/run_poc.sh || true

perf:
	@if [ -z "$(DEFENSE)" ]; then echo "make perf: give DEFENSE=flush or DEFENSE=asid"; \
	else $(COMPOSE) $(ENVS) sim bash sim/perf/run_perf.sh || true; fi

clean:
	@$(COMPOSE) sim rm -rf build || true
