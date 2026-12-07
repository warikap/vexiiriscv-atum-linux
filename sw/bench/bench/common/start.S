/*
 * Benchmark entry point at 0x80000000 (DDR), entered from the boot ROM in
 * M-mode with interrupts disabled (a0 = mhartid, a1 = 0, both unused).
 * Sets gp/sp, installs a trap vector, clears .bss, runs main(), then
 * bench_report() and halts in a wfi loop.
 */
    .section .text.start, "ax"
    .globl _start
_start:
    .option push
    .option norelax
    la      gp, __global_pointer$
    .option pop
    la      sp, _stack_top

    la      t0, trap_vector
    csrw    mtvec, t0

    la      t0, _bss_start
    la      t1, _bss_end
1:  bgeu    t0, t1, 2f
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       1b
2:
    li      a0, 0
    li      a1, 0
    call    main
    call    bench_report
    call    hal_halt
3:  j       3b

    .text
    .balign 4
trap_vector:
    la      sp, _stack_top
    csrr    a0, mcause
    csrr    a1, mepc
    csrr    a2, mtval
    call    hal_trap
4:  j       4b
