# meta-atum-vexii

Yocto (scarthgap) layer for VexiiRiscv on the Terasic Atum A3 Nano
(Agilex 3): machine `atum-vexii` (rv32ima, ilp32 soft-float), linux-yocto
6.6 with a bundled BusyBox initramfs (`atum-image-initramfs`), board DTB
from `sw/dts` (system clock `ATUM_SYS_HZ`, default 133.33 MHz; console
rate `ATUM_CONSOLE_BAUD`, default 921 600 bd; 125 MHz fallback at
460 800 bd: `kas build atum-vexii.yml:meta-atum-vexii/kas/sys-hz-125.yml`), and upstream
OpenSBI 1.4 (`generic`) as `fw_payload` with Linux and the DTB built in.
Build: `kas build atum-vexii.yml` in the repository root.

No network in v1: no Ethernet driver, no IPv4 stack (`CONFIG_INET=n`),
no DHCP, no SSH. The console is `ttyS0` (altera_16550_uart, 921 600 bd;
460 800 bd in the 125 MHz fallback), root logs in without a password.
The rate is the same everywhere: boot ROM (`UART_BAUD`), OpenSBI, Linux
(earlycon, console, getty) and `tools/uart_load.py` (default 921600,
`ATUM_BAUD` / `-b` for another rate).

The root file system is the initramfs in RAM: every change made on the
board is lost at the next boot. Permanent changes go into the layer or
`atum-vexii.yml`, followed by a rebuild.

Load on the board (boot ROM waiting for an image):

    python3 tools/uart_load.py build/tmp/deploy/images/atum-vexii/fw_payload.elf --term

or, after loading without `--term`, a terminal on the same port:

    picocom -b 921600 /dev/serial/by-id/<FT2232H UART port>

125 MHz fallback (bitstream with `bootrom-125.hex`):

    ATUM_BAUD=460800 python3 tools/uart_load.py build/tmp-125/deploy/images/atum-vexii/fw_payload.elf --term
    picocom -b 460800 /dev/serial/by-id/<FT2232H UART port>

BusyBox also has `devmem` for register access from the shell, e.g.
`devmem 0x94000000` reads the input PIO (SW[1:0], KEY[1]).
