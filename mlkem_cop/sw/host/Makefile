# Host check of the co-processor driver (sw/lib/mlkem_hw.c).
# Builds the unchanged mlkem_c tests (kat_test.c, test.c) against mlkem_hw.c,
# with every co-processor instruction executed by the emulator sw/lib/cop_emu.c.
#   make kat    100 NIST KAT vectors
#   make test   random round trips and tampered ciphertexts
MLKEM_C ?= ../../../mlkem_c
KATDIR  ?= ../../../ara/kyber_kem_hardware/kyber_package/vectors/vecs_kemtop_nist
CFLAGS  ?= -O2 -Wall -Wextra -DMLKEM_K=3
CPPFLAGS = -DMLKEM_COP_EMU -I$(MLKEM_C) -I../apps -I../lib
SRCS     = ../lib/mlkem_hw.c ../lib/cop_emu.c

kat_test_hw: $(SRCS) $(MLKEM_C)/kat_test.c ../apps/mlkem_cop.h ; $(CC) $(CFLAGS) $(CPPFLAGS) -o $@ $(SRCS) $(MLKEM_C)/kat_test.c
test_hw:     $(SRCS) $(MLKEM_C)/test.c ../apps/mlkem_cop.h     ; $(CC) $(CFLAGS) $(CPPFLAGS) -o $@ $(SRCS) $(MLKEM_C)/test.c
kat:  kat_test_hw ; ./kat_test_hw $(KATDIR)/kat_vec_*.txt
test: test_hw     ; ./test_hw
clean: ; rm -f kat_test_hw test_hw
.PHONY: kat test clean
