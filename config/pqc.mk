# Ara configuration used to run ML-KEM-768 end to end on the vector unit.
#
# The PQC unit works on a whole object inside one lane, and the largest
# object (the 2400-byte secret key, or a 192-word buffer with LMUL = 8) must
# fit in one lane's slice of a register group: 8 registers x VLEN/8/nr_lanes
# bytes = 8 x 1024 B = 8 KiB with the values below.

# Number of vector lanes
nr_lanes ?= 2

# Length of each vector register (in bits)
vlen ?= 16384
