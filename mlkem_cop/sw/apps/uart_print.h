/* Minimal console output through the CVA6 testharness mock UART.
 *
 * The Verilator testharness does not serve HTIF system calls, so printf from
 * syscalls.c blocks. These helpers write characters straight to the UART
 * transmit register at 0x10000000 (word-spaced 16550 registers).
 */
#ifndef UART_PRINT_H
#define UART_PRINT_H
#include <stdint.h>

#define UART_BASE ((volatile uint32_t *)(uintptr_t)0x10000000)
#define UART_THR 0
#define UART_LSR 5
#define UART_THRE (1u << 5)
#define UART_TEMT (1u << 6)

static inline void uart_putc(char c) {
    while (!(UART_BASE[UART_LSR] & UART_THRE))
        ;
    UART_BASE[UART_THR] = (uint32_t)c;
    __asm__ volatile("fence iorw, iorw" ::: "memory");
}

static inline void uart_puts(const char *s) {
    while (*s) uart_putc(*s++);
}

/* Unsigned decimal. */
static inline void uart_putu(uint64_t v) {
    char buf[21]; int n = 0;
    do { buf[n++] = (char)('0' + v % 10); v /= 10; } while (v);
    while (n) uart_putc(buf[--n]);
}

/* Hexadecimal with 0x prefix. */
static inline void uart_putx(uint64_t v) {
    char buf[16]; int n = 0;
    uart_puts("0x");
    do { unsigned d = v & 15; buf[n++] = (char)(d < 10 ? '0' + d : 'a' + d - 10); v >>= 4; } while (v);
    while (n) uart_putc(buf[--n]);
}

/* Wait until the last character has left the UART. */
static inline void uart_flush(void) {
    while (!(UART_BASE[UART_LSR] & UART_TEMT))
        ;
    __asm__ volatile("fence iorw, iorw" ::: "memory");
}

#endif
