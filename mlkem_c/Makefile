# make [MLKEM_K=2|3|4]   (default 3 = ML-KEM-768)
MLKEM_K ?= 3
CFLAGS  ?= -O2 -Wall -Wextra -DMLKEM_K=$(MLKEM_K)
all: test kat_test
test: mlkem.c test.c mlkem.h ; $(CC) $(CFLAGS) -o $@ mlkem.c test.c
kat_test: mlkem.c kat_test.c mlkem.h ; $(CC) $(CFLAGS) -o $@ mlkem.c kat_test.c
clean: ; rm -f test kat_test
