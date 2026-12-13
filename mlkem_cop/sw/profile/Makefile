# Host-side kernel profile of the reference C code (ML-KEM-768).
# Prints time per kernel weighted by its call count per KeyGen+Encaps+Decaps.
MLKEM_C ?= ../../../mlkem_c
kernel_profile: kernel_profile.c ; $(CC) -O2 -DMLKEM_K=3 -I$(MLKEM_C) -o $@ $<
run: kernel_profile ; ./kernel_profile
clean: ; rm -f kernel_profile
.PHONY: run clean
