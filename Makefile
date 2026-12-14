# Lays out the Xalior.Gauntlet core as an SD card tree, ready to copy onto
# the card root with: rsync -a $(STAGING)/ /Volumes/<card>/
#
#   make stage RBF=<path to bitstream.rbf_r> [STAGING=<dir>]
#
# RBF is the bit-reversed bitstream built from src/fpga/ap_core.qpf.
# The platform files and the game ROMs (Assets/gauntlet/common/) are not
# part of the tree; they are already on a card that runs the obsidian core.

STAGING ?= staging
RBF     ?= src/fpga/output_files/bitstream.rbf_r

CORE   := Xalior.Gauntlet
CORES  := $(STAGING)/Cores/$(CORE)
ASSETS := $(STAGING)/Assets/gauntlet/$(CORE)

.PHONY: stage
stage:
	@test -f "$(RBF)" || { echo "no bitstream at $(RBF)"; exit 1; }
	rm -rf "$(CORES)" "$(ASSETS)"
	mkdir -p "$(CORES)" "$(ASSETS)"
	cp dist/Cores/$(CORE)/*.json "$(CORES)/"
	cp "$(RBF)" "$(CORES)/bitstream.rbf_r"
	cp dist/Assets/gauntlet/$(CORE)/*.json "$(ASSETS)/"
