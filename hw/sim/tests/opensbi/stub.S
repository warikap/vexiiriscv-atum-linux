/*
 * Simulation boot ROM stub for the OpenSBI test (E4-VS).
 *
 * The testbench preloads fw_payload.bin into the DDR model at 0x80000000
 * (+ddr_load), so the UART loader of the real boot ROM is skipped. The
 * hand-over state matches the real ROM (hw/bootrom/start.S, main.c):
 * M-mode, mstatus.MIE = 0, mie = 0, a0 = mhartid, a1 = 0, fence; fence.i,
 * then jump to 0x80000000.
 *
 * Built with -DSTUB_PIO_OUT=<v> (opensbi_stub_led.bin) the stub first writes
 * <v> to the output PIO data register (0x9401_0000), as the LEDs left on by
 * the boot ROM: the syscon-reboot read-modify-write of OpenSBI must keep
 * these bits when it sets bit 3 (test-opensbi-reboot).
 */
	.section .text.start, "ax", %progbits
	.globl	_start
_start:
	csrci	mstatus, 8		/* MIE = 0 */
	csrw	mie, zero
#ifdef STUB_PIO_OUT
	li	t0, 0x94010000
	li	t1, STUB_PIO_OUT
	sw	t1, 0(t0)
#endif
	csrr	a0, mhartid
	li	a1, 0
	fence
	fence.i
	li	t0, 0x80000000
	jr	t0
