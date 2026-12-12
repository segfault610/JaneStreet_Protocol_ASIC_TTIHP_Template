/* pgbridge: runs on the board as root and lets a program on the PC use the harness.
 * Requests on stdin, answers on stdout (normally through ssh):
 *   'X' length(2, low byte first) bytes...   one SPI transfer; answer: as many bytes
 *   'W' register value(4)                    write a harness register; no answer
 *   'R' register                             read it; answer: 4 bytes
 */
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/mman.h>
#include <unistd.h>

#define BASE 0xFF230000u
#define ID   0x504F4C59u

static volatile uint32_t *reg;

static int need(void *p, size_t n) { return fread(p, 1, n, stdin) == n; }

int main(void)
{
    static uint8_t buf[65536];
    int c, fd = open("/dev/mem", O_RDWR | O_SYNC);
    if (fd < 0) { perror("/dev/mem"); return 1; }
    reg = mmap(0, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, fd, BASE);
    if (reg == MAP_FAILED) { perror("mmap"); return 1; }
    if (reg[0] != ID) { fprintf(stderr, "wrong FPGA image: ID is %08x\n", reg[0]); return 1; }

    while ((c = getchar()) != EOF) {
        uint8_t h[5];
        if (c == 'X') {
            if (!need(h, 2)) break;
            size_t n = h[0] | h[1] << 8;
            if (!need(buf, n)) break;
            uint32_t ctrl = reg[3];
            reg[3] = ctrl & ~1u;
            for (size_t i = 0; i < n; i++) {
                uint32_t r;
                reg[2] = buf[i];
                while ((r = reg[2]) & 256) { }
                buf[i] = r;
            }
            reg[3] = ctrl | 1u;
            fwrite(buf, 1, n, stdout);
            fflush(stdout);
        } else if (c == 'W') {
            if (!need(h, 5)) break;
            reg[h[0] & 7] = h[1] | h[2] << 8 | h[3] << 16 | (uint32_t)h[4] << 24;
        } else if (c == 'R') {
            if (!need(h, 1)) break;
            uint32_t v = reg[h[0] & 7];
            uint8_t o[4] = { v, v >> 8, v >> 16, v >> 24 };
            fwrite(o, 1, 4, stdout);
            fflush(stdout);
        } else {
            fprintf(stderr, "unknown request %02x\n", c);
            return 1;
        }
    }
    return 0;
}
