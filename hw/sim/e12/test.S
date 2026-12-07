/*
 * E1.2-V: AXI4 -> Platform Designer (burst adapter) -> Avalon test for the
 * vexii_axi component in the pd_sim system (copy of hw/ip/vexii/test/pd_check
 * with a 64 KiB RAM on m_axi_mem). Runs in M-mode from the on-chip "ROM" at 0
 * (pBus, AXI4-Lite), no stack, no .data.
 *
 *   T1  IRQ: UART THRE interrupt (PD IRQ 0) -> irq[1] -> PLIC source 1 ->
 *       MEIP -> M trap, mcause = 0x8000000B, PLIC claim (context 0) = 1
 *   T2  fill SRC (16 KiB) with a pattern through the D$, memcpy SRC -> DST
 *       (16 KiB), read EVICT (32 KiB) so that every dirty line is written
 *       back (refills + writebacks of 64-byte lines = 16-beat AXI bursts),
 *       verify DST and SRC (refilled from RAM)
 *   T3  byte / halfword stores and loads in one line, evict, verify
 *   T4  copy a routine to RAM, fence.i, run it from RAM (I$ refills on
 *       m_axi_mem, ARID of the fetch path, interleaved with D$ traffic):
 *       DST -> SRC copy, evict, verify SRC
 *   T5  final evict pass so that the testbench can check the RAM contents
 * Result: "PASS\n" or "FAIL <code>\n" on the UART THR (the testbench reads
 * the THR writes on the Avalon side and stops on '\n').
 *
 * Pattern of word i (byte offset 4*i in its region): i * 0x9E3779B1 ^ SEED.
 */
.equ RAM_BASE,   0x80000000
.equ SRC,        0x80000000
.equ DST,        0x80004000
.equ EVICT,      0x80008000
.equ REG_WORDS,  4096               /* 16 KiB */
.equ RAM_CODE,   0x8000FC00         /* T4 routine (inside EVICT, read only there) */
.equ EVICT_SIZE, 0x8000             /* 32 KiB */
.equ SEED,       0x5A5A0000
.equ GOLDEN,     0x9E3779B1

.equ UART,       0x92000000
.equ U_THR,      0x00
.equ U_IER,      0x04
.equ U_IIR,      0x08
.equ U_LCR,      0x0C
.equ U_LSR,      0x14

.equ PLIC,       0xF0C00000
.equ PLIC_EN0,   0xF0C02000
.equ PLIC_THR0,  0xF0E00000
.equ PLIC_CLM0,  0xF0E00004

/* s0 = failure code (0 = ok), s1 = irq taken flag, s2 = claimed id,
 * s3 = mcause seen in the trap */

    .section .text.start, "ax"
    .globl _start
_start:
    la      t0, mtrap
    csrw    mtvec, t0
    csrw    mie, zero
    csrw    mstatus, zero
    li      s0, 0
    li      s1, 0
    li      s2, 0
    li      s3, 0

    /* ---------------- T1: interrupt path ---------------- */
    li      t0, PLIC
    li      t1, 1
    sw      t1, 4(t0)               /* priority[1] = 1 */
    li      t0, PLIC_EN0
    li      t1, 2
    sw      t1, 0(t0)               /* context 0 enable: source 1 */
    li      t0, PLIC_THR0
    sw      zero, 0(t0)             /* threshold 0 */
    li      t0, UART
    li      t1, 0x02
    sw      t1, U_IER(t0)           /* ETBEI: THR empty -> intr */
    li      t1, 0x800
    csrw    mie, t1                 /* MEIE */
    csrsi   mstatus, 8              /* MIE */
    li      t2, 2000
1:  bnez    s1, 2f
    addi    t2, t2, -1
    bnez    t2, 1b
2:  csrci   mstatus, 8
    csrw    mie, zero
    li      t0, 1
    beqz    s1, fail_irq_none
    bne     s2, t0, fail_irq_id
    li      t0, 0x8000000B
    bne     s3, t0, fail_irq_cause

    /* UART for the console: 8N1, divisor 1, FIFOs on */
    li      t0, UART
    li      t1, 0x83
    sw      t1, U_LCR(t0)
    li      t1, 1
    sw      t1, U_THR(t0)           /* DLL */
    sw      zero, U_IER(t0)         /* DLM */
    li      t1, 0x03
    sw      t1, U_LCR(t0)
    li      t1, 0x07
    sw      t1, U_IIR(t0)           /* FCR */

    /* ---------------- T2: fill, memcpy, evict, verify ---------------- */
    li      a0, SRC
    li      a1, REG_WORDS
    li      a2, GOLDEN
    li      a3, SEED
    li      t0, 0                   /* i */
3:  mul     t1, t0, a2
    xor     t1, t1, a3
    sw      t1, 0(a0)
    addi    a0, a0, 4
    addi    t0, t0, 1
    bne     t0, a1, 3b

    li      a0, SRC
    li      a4, DST
    li      t0, 0
4:  lw      t1, 0(a0)
    sw      t1, 0(a4)
    addi    a0, a0, 4
    addi    a4, a4, 4
    addi    t0, t0, 1
    bne     t0, a1, 4b

    jal     ra, evict

    li      a0, DST
    li      s4, 2                   /* failure code if DST is wrong */
    jal     ra, verify
    li      a0, SRC
    li      s4, 3
    jal     ra, verify

    /* ---------------- T3: sub-word accesses ---------------- */
    li      a0, DST + 0x100         /* one 64-byte line */
    li      t1, 0x11
    sb      t1, 0(a0)
    li      t1, 0x22
    sb      t1, 1(a0)
    li      t1, 0x4433
    sh      t1, 2(a0)
    li      t1, 0x66
    sb      t1, 5(a0)
    li      t1, 0x8877
    sh      t1, 62(a0)
    jal     ra, evict
    li      a0, DST + 0x100
    lw      t1, 0(a0)
    li      t2, 0x44332211
    li      s0, 4
    bne     t1, t2, fail
    lbu     t1, 5(a0)
    li      t2, 0x66
    li      s0, 5
    bne     t1, t2, fail
    lhu     t1, 62(a0)
    li      t2, 0x8877
    li      s0, 6
    bne     t1, t2, fail
    li      s0, 0
    /* restore the pattern words touched by T3 (index 0x40, 0x41, 0x4F) */
    li      a2, GOLDEN
    li      a3, SEED
    li      t0, 0x40
    mul     t1, t0, a2
    xor     t1, t1, a3
    sw      t1, 0(a0)
    li      t0, 0x41
    mul     t1, t0, a2
    xor     t1, t1, a3
    sw      t1, 4(a0)
    li      t0, 0x4F
    mul     t1, t0, a2
    xor     t1, t1, a3
    sw      t1, 60(a0)

    /* ---------------- T4: code in RAM (I$ refills on m_axi_mem) -------- */
    la      a0, ram_fn_start
    la      a1, ram_fn_end
    li      a2, RAM_CODE
1:  lw      t1, 0(a0)
    sw      t1, 0(a2)
    addi    a0, a0, 4
    addi    a2, a2, 4
    bltu    a0, a1, 1b
    fence.i
    li      a0, DST
    li      a1, SRC
    li      a2, REG_WORDS
    li      t0, RAM_CODE
    jalr    ra, 0(t0)               /* copy DST -> SRC from RAM */
    jal     ra, evict
    li      a0, SRC
    li      s4, 7
    jal     ra, verify

    /* ---------------- T5: final evict ---------------- */
    jal     ra, evict
    fence

    la      a0, msg_pass
    jal     ra, puts
done:
    j       done

fail_irq_none:
    li      s0, 0x10
    j       fail
fail_irq_id:
    li      s0, 0x11
    j       fail
fail_irq_cause:
    li      s0, 0x12
    j       fail
fail:
    la      a0, msg_fail
    jal     ra, puts
    /* code as two hex digits */
    srli    a0, s0, 4
    jal     ra, puthex
    andi    a0, s0, 15
    jal     ra, puthex
    li      a0, '\n'
    jal     ra, putc
    j       done

/* Read EVICT_SIZE bytes, one word per 64-byte line (clobbers t0-t2) */
evict:
    li      t0, EVICT
    li      t1, EVICT + EVICT_SIZE
1:  lw      t2, 0(t0)
    addi    t0, t0, 64
    bne     t0, t1, 1b
    ret

/* Verify REG_WORDS pattern words at a0; on error s0 = s4 and jump to fail
 * (clobbers t0-t3, a0-a3) */
verify:
    li      a1, REG_WORDS
    li      a2, GOLDEN
    li      a3, SEED
    li      t0, 0
1:  mul     t1, t0, a2
    xor     t1, t1, a3
    lw      t2, 0(a0)
    beq     t1, t2, 2f
    mv      s0, s4
    j       fail
2:  addi    a0, a0, 4
    addi    t0, t0, 1
    bne     t0, a1, 1b
    ret

/* Console: putc waits for LSR.THRE (clobbers t0, t1) */
putc:
    li      t0, UART
1:  lw      t1, U_LSR(t0)
    andi    t1, t1, 0x20
    beqz    t1, 1b
    sw      a0, U_THR(t0)
    ret

puts:                               /* a0 = string; uses a5, a6 */
    mv      a6, ra
    mv      a5, a0
1:  lbu     a0, 0(a5)
    beqz    a0, 2f
    jal     ra, putc
    addi    a5, a5, 1
    j       1b
2:  mv      ra, a6
    ret

puthex:                             /* a0 = 0..15 */
    li      t0, 10
    blt     a0, t0, 1f
    addi    a0, a0, 'A' - 10
    j       putc
1:  addi    a0, a0, '0'
    j       putc

/* Position-independent copy routine, executed from RAM_CODE (T4):
 * a0 = source, a1 = destination, a2 = words. Unrolled so that it spans
 * several cache lines (I$ refills). */
    .balign 64
ram_fn_start:
1:  lw      t1, 0(a0)
    lw      t2, 4(a0)
    lw      t3, 8(a0)
    lw      t4, 12(a0)
    sw      t1, 0(a1)
    sw      t2, 4(a1)
    sw      t3, 8(a1)
    sw      t4, 12(a1)
    j       2f
    .balign 64
2:  lw      t1, 16(a0)
    lw      t2, 20(a0)
    lw      t3, 24(a0)
    lw      t4, 28(a0)
    sw      t1, 16(a1)
    sw      t2, 20(a1)
    sw      t3, 24(a1)
    sw      t4, 28(a1)
    j       3f
    .balign 64
3:  addi    a0, a0, 32
    addi    a1, a1, 32
    addi    a2, a2, -8
    bnez    a2, 1b
    ret
ram_fn_end:

/* M trap: external interrupt -> claim, silence the UART, complete */
    .balign 4
mtrap:
    csrr    s3, mcause
    li      t3, PLIC_CLM0
    lw      s2, 0(t3)               /* claim */
    li      t4, UART
    sw      zero, U_IER(t4)         /* drop the THRE interrupt */
    lw      t5, U_IIR(t4)
    sw      s2, 0(t3)               /* complete */
    li      s1, 1
    bgez    s3, 1f                  /* synchronous exception: give up */
    mret
1:  li      s0, 0x13
    csrw    mstatus, zero
    la      t3, fail
    csrw    mepc, t3
    mret

    .section .rodata
msg_pass: .asciz "PASS\n"
msg_fail: .asciz "FAIL "
