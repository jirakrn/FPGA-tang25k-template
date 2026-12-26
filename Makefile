# Tang Primer 25K (GW5A-25A) FPGA Project Template Makefile
PROJECT             ?= blink
TOP                 ?= top
BOARD               ?= tangprimer25k
DEVICE              := GW5A-LV25MG121NC1/I0
FAMILY_SYNTH        := gw5a
FAMILY_PNR          := GW5A-25A
FREQ_MHZ            ?= 50

# Set DEBUG=0 to completely strip the UART debug bridge and free B3/C3 pins.
DEBUG               ?= 1

# Opt-in prebuilt IP modules from ip/<name>/ (blank = not compiled into bitstream).
# Example: IP_MODULES := pwm encoder safety spi can
IP_MODULES          ?=

BUILD_DIR           := build
GEN_DIR             := $(BUILD_DIR)/gen
REG_HEADER          := $(GEN_DIR)/reg_map.svh
REGS_JSON           ?= regs.json
CONFIG_STAMP        := $(BUILD_DIR)/.config_stamp
CONFIG_SIG          := DEBUG=$(DEBUG)|IP=$(IP_MODULES)|TOP=$(TOP)|PROJECT=$(PROJECT)
BASE_CST            ?= constraints/tangprimer25k.cst
DEBUG_CST           ?= constraints/tangprimer25k_debug.cst
ACTIVE_CST          := $(BUILD_DIR)/active.cst

SIM_TB              ?= sim/tb_top.cpp
SIM_HALF_PERIOD     ?= 4
SIM_DBG_CLK_FREQ_HZ ?= 1000
SIM_DBG_BAUD_RATE   ?= 250
WAVE                ?= $(BUILD_DIR)/wave.fst
ILA_MASK            ?= 0
ILA_VAL             ?= 0
ILA_OUT             ?= $(BUILD_DIR)/ila.vcd
OUT_MHZ             ?= 100

DOCKER              ?= docker
DOCKER_IMAGE        ?= tangprimer25k-fpga:20261225
DOCKER_SELINUX_OPT  := $(if $(wildcard /sys/fs/selinux/enforce),:z,)
DOCKER_RUN          = $(DOCKER) run --rm --user $(shell id -u):$(shell id -g) \
                        -e HOME=/tmp -v "$(CURDIR):/work$(DOCKER_SELINUX_OPT)" $(DOCKER_IMAGE)

# Automatically discover nested SystemVerilog sources (e.g., src/common/, src/pwm/)
CORE_SRCS           := $(sort $(shell find src -path src/debug -prune -o -name '*.sv' -print))
DEBUG_SRCS          := $(sort $(shell find src/debug -name '*.sv' -print 2>/dev/null))
IP_SRCS             := $(sort $(foreach m,$(IP_MODULES),$(filter-out %/tb_%.sv,$(wildcard ip/$(m)/*.sv))))
SV_UNIT_TBS         := $(sort $(wildcard sim/tb_*.sv))
IP_UNIT_TBS         := $(sort $(wildcard ip/*/tb_*.sv))

ifeq ($(DEBUG),1)
SRCS                := $(CORE_SRCS) $(IP_SRCS) $(DEBUG_SRCS)
SV_DEFINES          := -DENABLE_DEBUG
CST_INPUTS          := $(BASE_CST) $(DEBUG_CST)
SIM_DBG_FLAGS       := -DSIM_DEBUG -DSIM_DBG_CLK_FREQ_HZ=$(SIM_DBG_CLK_FREQ_HZ) -DSIM_DBG_BAUD_RATE=$(SIM_DBG_BAUD_RATE)
SIM_DBG_PARAMS      := -GDBG_CLK_FREQ_HZ=$(SIM_DBG_CLK_FREQ_HZ) -GDBG_BAUD_RATE=$(SIM_DBG_BAUD_RATE)
else
SRCS                := $(CORE_SRCS) $(IP_SRCS)
SV_DEFINES          :=
CST_INPUTS          := $(BASE_CST)
SIM_DBG_FLAGS       :=
SIM_DBG_PARAMS      :=
endif

SYNTH_JSON          := $(BUILD_DIR)/$(PROJECT)_synth.json
SYNTH_LOG           := $(BUILD_DIR)/synth.log
PNR_JSON            := $(BUILD_DIR)/$(PROJECT)_pnr.json
PNR_LOG             := $(BUILD_DIR)/pnr.log
BITSTREAM           := $(BUILD_DIR)/$(PROJECT).fs
SIM_BIN             := $(BUILD_DIR)/sim/tb_top/V$(TOP)

YOSYS               ?= yosys
NEXTPNR             ?= nextpnr-himbaechel
OSS_GOWIN_PACK      := $(HOME)/opt/oss-cad-suite/bin/gowin_pack
GOWIN_PACK          ?= $(if $(wildcard $(OSS_GOWIN_PACK)),$(OSS_GOWIN_PACK),gowin_pack)
OSS_GOWIN_PLL       := $(HOME)/opt/oss-cad-suite/bin/gowin_pll
GOWIN_PLL           ?= $(if $(wildcard $(OSS_GOWIN_PLL)),$(OSS_GOWIN_PLL),gowin_pll)
OPENFPGALOADER      ?= openFPGALoader
VERILATOR           ?= verilator
WAVE_VIEWER         ?= surfer
PYTHON              ?= python3

.PHONY: all bit synth pnr gen-regs filelist lint sim test-sv test-ip test wave \
        report pll detect flash flash-persist dbg-test ila ila-wave hil check \
        docker-build docker-check docker-shell clean help FORCE

all: bit

help:
	@echo "Targets:"
	@echo "  make / make bit       Build bitstream ($(BITSTREAM)) [DEBUG=$(DEBUG)]"
	@echo "  make report           Print LUT/DFF/BSRAM utilization and Fmax summary"
	@echo "  make synth            Run Yosys synthesis (saves $(SYNTH_LOG))"
	@echo "  make pnr              Run nextpnr-himbaechel P&R (saves $(PNR_LOG))"
	@echo "  make gen-regs         Generate $(REG_HEADER) from $(REGS_JSON)"
	@echo "  make filelist         Generate .slang/build.f for IDE / slang-server"
	@echo "  make lint             Run Verilator lint check (-Wall)"
	@echo "  make sim              Run top-level Verilator testbench -> $(BUILD_DIR)/wave.fst"
	@echo "  make test             Run all project unit testbenches (sim/tb_*.sv + sim/tb_top.cpp)"
	@echo "  make test-ip          Run standalone Verilator unit tests for all ip/* modules"
	@echo "  make wave             Open $(WAVE) in $(WAVE_VIEWER)"
	@echo "  make pll OUT_MHZ=100  Generate experimental GW5A-25 PLL via gowin_pll"
	@echo "  make detect           Detect connected FPGA board via JTAG"
	@echo "  make flash            Load bitstream into volatile SRAM"
	@echo "  make flash-persist    Write bitstream to SPI flash"
	@echo "  make dbg-test         Quick UART ID + scratchpad check"
	@echo "  make ila              Capture 50 MHz BSRAM ILA trace -> $(ILA_OUT)"
	@echo "  make ila-wave         Capture BSRAM ILA trace and open in $(WAVE_VIEWER)"
	@echo "  make hil              Run full Python HIL unittest suite (tests/)"
	@echo "  make check            Full gate: lint + test + test-ip + DEBUG=0/1 builds + reports"
	@echo "  make docker-build     Build pinned oss-cad-suite Docker verification image"
	@echo "  make docker-check     Run full 'make check' inside the verified Docker container"
	@echo "  make docker-shell     Open an interactive shell inside the Docker container"
	@echo "  make clean            Remove build artifacts"
	@echo ""
	@echo "Options:"
	@echo "  DEBUG=1 (default)     Include universal UART debug bridge (B3/C3)"
	@echo "  DEBUG=0               Strip debug bridge completely (0 LUTs, frees B3/C3)"
	@echo "  IP_MODULES=\"...\"      Opt-in modules from ip/ (e.g. \"pwm encoder safety spi can\")"
	@echo "  ILA_MASK / ILA_VAL    32-bit ILA trigger mask & match value (default 0 = immediate)"
	@echo "  WAVE=<path.fst>       Waveform file for 'make wave'"

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

$(REG_HEADER): $(REGS_JSON) tools/gen_regs.py | $(BUILD_DIR)
	$(PYTHON) tools/gen_regs.py $(REGS_JSON) $@

gen-regs: $(REG_HEADER)

filelist: $(REG_HEADER)
	@mkdir -p .slang
	@printf '%s\n' -I$(GEN_DIR) -DENABLE_DEBUG $(CORE_SRCS) $(IP_SRCS) $(DEBUG_SRCS) > .slang/build.f
	@echo "Updated .slang/build.f"

# Track build options so changing DEBUG or IP_MODULES triggers a rebuild automatically
$(CONFIG_STAMP): FORCE | $(BUILD_DIR)
	@old=$$(cat $@ 2>/dev/null || true); \
	if [ "$$old" != "$(CONFIG_SIG)" ]; then \
		printf '%s\n' "$(CONFIG_SIG)" > $@; \
	fi

$(ACTIVE_CST): $(CST_INPUTS) $(CONFIG_STAMP) | $(BUILD_DIR)
	cat $(CST_INPUTS) > $@

synth: $(SYNTH_JSON)

$(SYNTH_JSON): $(SRCS) $(REG_HEADER) $(CONFIG_STAMP) | $(BUILD_DIR)
	$(YOSYS) -l $(SYNTH_LOG) -p "read_verilog -sv -I$(GEN_DIR) $(SV_DEFINES) $(SRCS); synth_gowin -top $(TOP) -family $(FAMILY_SYNTH) -json $@"
	rm -f abc.history

pnr: $(PNR_JSON)

$(PNR_JSON): $(SYNTH_JSON) $(ACTIVE_CST) | $(BUILD_DIR)
	$(NEXTPNR) --json $< --write $@ --device $(DEVICE) --freq $(FREQ_MHZ) \
		--vopt family=$(FAMILY_PNR) --vopt cst=$(ACTIVE_CST) --log $(PNR_LOG)

bit: $(BITSTREAM)

$(BITSTREAM): $(PNR_JSON) | $(BUILD_DIR)
	$(GOWIN_PACK) -d $(FAMILY_PNR) --cpu_as_gpio -o $@ $<

report:
	$(PYTHON) tools/report.py $(PNR_LOG)

lint: $(SRCS) $(REG_HEADER)
	$(VERILATOR) --lint-only -Wall -I$(GEN_DIR) $(SV_DEFINES) --top-module $(TOP) $(SRCS)

sim: $(SRCS) $(SIM_TB) $(REG_HEADER) | $(BUILD_DIR)
	mkdir -p $(BUILD_DIR)/sim/tb_top
	$(VERILATOR) --cc --exe --build --trace-fst -Wall -j 0 \
		-I$(GEN_DIR) $(SV_DEFINES) \
		--top-module $(TOP) \
		-GHALF_PERIOD=$(SIM_HALF_PERIOD) \
		$(SIM_DBG_PARAMS) \
		-CFLAGS "-DSIM_HALF_PERIOD=$(SIM_HALF_PERIOD) $(SIM_DBG_FLAGS)" \
		-Mdir $(BUILD_DIR)/sim/tb_top/obj_dir \
		-o $(abspath $(SIM_BIN)) \
		$(SRCS) $(SIM_TB)
	$(SIM_BIN)

# Run each SystemVerilog unit testbench (sim/tb_<mod>.sv) in isolation
test-sv: $(SRCS) $(REG_HEADER) | $(BUILD_DIR)
	@set -e; \
	for tb in $(SV_UNIT_TBS); do \
		name=$$(basename $$tb .sv); \
		dir=$(BUILD_DIR)/sim/$$name; \
		mkdir -p $$dir; \
		echo "=== Unit test: $$name ==="; \
		$(VERILATOR) --binary --timing --trace-fst --timescale 1ns/1ps -Wall -j 0 \
			-I$(GEN_DIR) $(SV_DEFINES) \
			--top-module $$name \
			-Mdir $$dir/obj_dir \
			-o $(abspath $(BUILD_DIR))/sim/$$name/sim_bin \
			$(SRCS) $$tb; \
		$$dir/sim_bin; \
	done

# Run standalone Verilator unit tests for all opt-in ip/<mod>/ blocks
test-ip: $(CORE_SRCS) | $(BUILD_DIR)
	@set -e; \
	for tb in $(IP_UNIT_TBS); do \
		mod_dir=$$(dirname $$tb); \
		mod_name=$$(basename $$mod_dir); \
		tb_name=$$(basename $$tb .sv); \
		dir=$(BUILD_DIR)/sim/ip_$$mod_name; \
		mkdir -p $$dir; \
		ip_files=$$(ls $$mod_dir/*.sv | grep -v '/tb_'); \
		echo "=== IP unit test: ip/$$mod_name ($$tb_name) ==="; \
		$(VERILATOR) --binary --timing --trace-fst --timescale 1ns/1ps -Wall -j 0 \
			--top-module $$tb_name \
			-Mdir $$dir/obj_dir \
			-o $(abspath $(BUILD_DIR))/sim/ip_$$mod_name/sim_bin \
			src/common/*.sv $$ip_files $$tb; \
		$$dir/sim_bin; \
	done
	@echo "=== All IP unit tests passed ==="

test: test-sv sim
	@echo "=== All simulation tests passed ==="

wave:
	$(WAVE_VIEWER) $(WAVE)

pll:
	mkdir -p src/clock
	$(GOWIN_PLL) -d "GW5A-25 ES" -i $(FREQ_MHZ) -o $(OUT_MHZ) -m pll_$(OUT_MHZ)m -f src/clock/pll_$(OUT_MHZ)m.sv

detect:
	$(OPENFPGALOADER) -b $(BOARD) --detect

flash: $(BITSTREAM)
	$(OPENFPGALOADER) -b $(BOARD) $(BITSTREAM)

flash-persist: $(BITSTREAM)
	$(OPENFPGALOADER) -b $(BOARD) -f $(BITSTREAM)

dbg-test:
	$(PYTHON) tools/fpga_dbg.py test

ila:
	$(PYTHON) tools/fpga_dbg.py capture --mask $(ILA_MASK) --val $(ILA_VAL) --out $(ILA_OUT)

ila-wave: ila
	$(WAVE_VIEWER) $(ILA_OUT)

hil:
	$(PYTHON) -m unittest discover -s tests -v

docker-build:
	$(DOCKER) build -t $(DOCKER_IMAGE) .

docker-check:
	$(DOCKER_RUN) sh -c "make clean && make check"

docker-shell:
	$(DOCKER) run --rm -it --user $(shell id -u):$(shell id -g) \
		-e HOME=/tmp -v "$(CURDIR):/work$(DOCKER_SELINUX_OPT)" $(DOCKER_IMAGE) bash

check:
	$(MAKE) lint DEBUG=0
	$(MAKE) lint DEBUG=1
	$(MAKE) test DEBUG=1
	$(MAKE) test-ip
	$(MAKE) bit DEBUG=0
	$(MAKE) report
	$(MAKE) bit DEBUG=1
	$(MAKE) report

clean:
	rm -rf $(BUILD_DIR) abc.history
