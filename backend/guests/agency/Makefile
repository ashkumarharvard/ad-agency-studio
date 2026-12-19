# Builds the TrailBase WASM component and installs it into a depot.
TRAILDEPOT ?= ../../traildepot

build:
	cargo build --target wasm32-wasip2 --release

install: build
	mkdir -p $(TRAILDEPOT)/wasm
	cp target/wasm32-wasip2/release/agency_guest.wasm $(TRAILDEPOT)/wasm/agency.wasm

test:
	cargo test

.PHONY: build install test
