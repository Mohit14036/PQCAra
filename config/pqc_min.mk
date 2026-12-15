# PQC-only Ara: the configuration of pqc.mk with every feature the ML-KEM
# program does not use switched off (floating point in CVA6 and Ara,
# fixed-point instructions, segment loads/stores, vfrec7/vfrsqrt7).
# The standard Ara configurations are unchanged.
include $(dir $(lastword $(MAKEFILE_LIST)))pqc.mk
pqc_minimal := 1
# The runtime start-up code must not touch the FP registers or fcsr
DEFINES += -DPQC_NO_FPU
# The C library is built for the hard-float ABI, so keep that ABI but emit no
# FP instructions: printf's float formatting is switched off.
DEFINES    += -DPRINTF_DISABLE_SUPPORT_FLOAT
