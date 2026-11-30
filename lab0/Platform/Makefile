# Lab 0 RTL simulation with iverilog (no board). Loads small hand-written programs.
# make always returns 0; read the printed messages. Run inside the container, e.g. from the
# lab0 folder:
#   docker compose run --rm sim make sim-run PROG=sim/programs/alu.hex

# Load a program into the core built from hw/imports:
#   make sim-run PROG=sim/programs/alu.hex [LAT=12]
sim-run:
	@LAT=$(LAT) bash ./sim/run_prog.sh $(PROG) || true

# Lab 0 trace: stop after the instruction at DONE and print all registers.
#   make sim-step PROG=sim/programs/lab0_trace.hex DONE=6000020c [LAT=12]
sim-step:
	@bash ./sim/step.sh $(PROG) $(or $(DONE),-) $(or $(LAT),12) || true

# Delete the simulation build outputs.
clean:
	rm -rf build

.PHONY: sim-run sim-step clean
