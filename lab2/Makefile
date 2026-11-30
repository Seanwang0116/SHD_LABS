# Lab 2 shortcuts (run from this folder; needs Docker). Each target runs one TA script in the
# soc-build container. The scripts take no arguments; LAT and LATS are fixed.
# The result is the Overall line at the end of each report (make itself always returns 0).
#
#   make poc                     run_poc.sh on the original core (Part 1)
#   make poc  DEFENSE=csr        run_poc.sh on defenses/csr/ (also tag, random)
#   make keys                    run_keys.sh on defenses/random/ (16 keys, about 20 seconds)
#   make perf DEFENSE=csr        run_perf.sh on defenses/csr/ (also tag, random)
#   make clean                   delete Platform/build
#
# Optional: JOBS=<n> (simulations in parallel), NO_COLOR=1.

COMPOSE  := docker compose run --rm
ENVS      = $(if $(DEFENSE),-e DEFENSE=$(DEFENSE)) $(if $(JOBS),-e JOBS=$(JOBS)) $(if $(NO_COLOR),-e NO_COLOR=1)

.PHONY: help poc keys perf clean

help:
	@sed -n 's/^#   make/  make/p' Makefile

poc:
	@$(COMPOSE) $(ENVS) sim bash sim/poc/run_poc.sh || true

keys:
	@$(COMPOSE) -e DEFENSE=random $(if $(JOBS),-e JOBS=$(JOBS)) $(if $(NO_COLOR),-e NO_COLOR=1) sim bash sim/poc/run_keys.sh || true

perf:
	@if [ -z "$(DEFENSE)" ]; then echo "make perf: give DEFENSE=csr, tag or random"; \
	else $(COMPOSE) $(ENVS) sim bash sim/perf/run_perf.sh || true; fi

clean:
	@$(COMPOSE) sim rm -rf build || true
