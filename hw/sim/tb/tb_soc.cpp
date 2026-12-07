// Verilator testbench for the VexiiRiscv Platform Designer component top
// vexii_axi (hw/ip/vexii/src/vexii_axi.v + rtl/VexiiAtum.v +
// src/vexii_rams.v) on the Terasic Atum A3 Nano memory map (step E2.3).
//
// Adapted from the reference vexiiriscv-arty-linux/hw/sim/tb/tb_soc.cpp
// (Arty/Vivado): UART-Lite, AXI Quad SPI, irq_edge and the core probe are
// removed; the UART is altera_16550_uart, the GPIO is two
// altera_avalon_pio instances, the DDR is the 64 MiB SDR SDRAM behind the
// Platform Designer AXI4 -> Avalon path.
//
// C++ slave models stand in for the Platform Designer system
// (hw/AtumVexii/src/qsys/system.tcl):
//   m_axi_periph (pBus, AXI4-Lite):
//     0x0000_0000  intel_onchip_memory 32 KiB, writable, initialised from
//                  +rom= (bootrom.mem); its content survives a SoC reset
//                  (the on-chip RAM is only initialised by the FPGA
//                  configuration)
//     0x9200_0000  altera_16550_uart, span 512 B (9-bit byte address):
//                  registers from +0, stride 4 (RBR/THR/DLL 0x00,
//                  IER/DLH 0x04, IIR/FCR 0x08, LCR 0x0C, MCR 0x10,
//                  LSR 0x14, MSR 0x18, SCR 0x1C, AFR 0x100, TX_LOW 0x104),
//                  data in bits [7:0], no byteenable (a write with any
//                  strobe writes writedata[7:0]); FIFO depth 32 (system.tcl
//                  FIFO_DEPTH 32); level interrupt -> irq[1] (PD IRQ 0 =
//                  PLIC source 1)
//     0x9400_0000  altera_avalon_pio input (3 bits {KEY[1], SW[1:0]}),
//                  span 16 B, data at +0 (+pio_in=, default 0x4: KEY[1]
//                  released = 1, switches 0)
//     0x9401_0000  altera_avalon_pio output (4 bits: [2:0] LED[3:1],
//                  [3] soft reset request), span 16 B, data at +0, reads
//                  return the output register (output-only PIO read mux)
//     0x9600_0000  intel_mailbox_client CSR (64 B) + SDM / QSPI flash model
//                  (E6.2, see the Mailbox section)
//     0x9F00_0000  testbench control (simulation only, not in the SoC)
//     everything else: DECERR (Platform Designer interconnect without a
//     default slave), RDATA 0xDEC0DE1C
//   m_axi_mem (mBus, AXI4, ID 4): SDR SDRAM 64 MiB @ 0x8000_0000, sparse
//     pages filled with 0xCC; everything else DECERR.
//
// Read response order on m_axi_mem: in the Platform Designer system the
// AXI4 master NI is followed by a burst adapter and ONE Avalon slave (the
// SDRAM controller), which answers strictly in order, so by default all
// read bursts are returned in the order of their AR, whatever the ID, and
// the beats of one burst are never interleaved with another burst.
// +m_r_ooo (stress option, not the PD behaviour): whole bursts of
// different IDs may be returned out of order. The netlist accepts this:
// Axi4Bridge passes RID as the TileLink D source and looks the context up
// per source (ContextAsyncBufferFull a_ctx, io_query_id = d source), with
// a single beat tracker per D stream, i.e. reordering of complete bursts
// between IDs is fine, interleaving beats of different IDs is not (E1.2
// U2). The model never interleaves beats (a burst once started is
// returned to its end). With +m_r_ooo every read burst gets a random extra
// latency of 0..+mem_lat cycles (with or without +jitter), otherwise equal
// fixed latencies would keep the AR order.
//
// Testbench control (0x9F00_0000):
//   +0x00 W  finish, value = exit code (0 = PASS)
//   +0x04 W  character to the console (same stream as UART TX, no delay)
//   +0x08 R  testbench cycle counter (low 32 bits)
//   +0x0C W  log value (hex) on the TB log
//   +0x10 W  push a byte into the UART RX FIFO (as if received on the line)
//   +0x14 W  level of irq[31:2] (bits 31:2 of the value)
//   +0x18 R  number of rising edges of the UART interrupt
//
// Plusargs (bus models):
//   +jitter[=seed]       random READY stalls and response latencies on both buses
//   +m_aw_mode=0|1|2     mBus AWREADY: 0 independent of W; 1 only after at least
//                        one W beat of that burst was accepted (W before AW);
//                        2 only after the whole W burst (WLAST) was accepted
//   +p_aw_mode=0|1       pBus AWREADY: 0 independent; 1 only after the W beat
//   +m_w_needs_aw        mBus WREADY only while an AW is pending
//   +m_r_ooo             mBus read bursts of different IDs out of order (see above)
//   +mem_lat=<n>         mBus first-beat read / B latency base (default 12)
//   +io_lat=<n>          pBus R/B latency base (default 2)
// Plusargs (UART / host model, see RxFeeder):
//   +rx=<file> [+rx_proto] [+rx_after=<text>] [+rx_cycles=<n>] [+rx_send_rest]
//   +tx_cycles=<n>       fixed cycles per TX byte. Default: the character
//                        time of the programmed line settings,
//                        16 x divisor x bits (8N1, divisor 68 -> 10880 cycles
//                        = 114890 bd at 125 MHz); until a divisor is
//                        programmed 1600
//   +rx_cycles=<n>       fixed cycles per RX byte (default: like TX; 0 =
//                        flow controlled: a byte whenever the FIFO has room)
//   +txlog=<file>        copy of the console stream, +quiet: no echo to stdout
//   +rx_oe_at=<frame>:<n> set the RX overrun flag after payload byte n of frame
//   +tx_end=<text>       at the first instruction fetch from SDRAM the UART TX
//                        must be idle and the console must end with <text>
//   +rom_text_end=<a>    end of the ROM .text: pBus reads below it count as fetches
// Plusargs (other):
//   +rom=<file>          ROM image (.bin, or .mem with one hex word per line)
//   +rom_guard=<a>       pBus writes below <a> (ROM .text/.rodata/.data) are
//                        a FAIL (the boot ROM may only write .bss and stack)
//   +pio_in=<n>          PIO input value {KEY[1], SW[1:0]} (default 0x4)
//   +sw=<n>              SW[1:0] of the PIO input (overrides those bits of +pio_in)
//   +flash=<file>[@off] +mbx_*  QSPI flash / mailbox model, see the Mailbox section
//   +expect=<text>       repeatable, ordered; PASS when all were seen
//   +expect_n=<text>:<n> PASS also needs <text> seen exactly n times
//   +fail_on=<text>      repeatable; FAIL as soon as the text is seen
//   +post_cycles=<n>     cycles simulated after the last expect (default 2000)
//   +max_cycles=<n>      timeout -> FAIL (default 50,000,000)
//   +check_mem=<addr>:<file>  repeatable: compare SDRAM with <file> at the
//                        first instruction fetch from SDRAM (first mBus AR
//                        with ID +ifetch_id, default 0)
//   +trace=<file.fst>    FST waveform (+trace_start=<cycle>)
//   +bus_log=<n>         print the first n bus transactions
//   +ddr_load=<addr>:<file>  repeatable: preload a binary into the SDRAM
//                        model before reset (test-opensbi)
// SoC reset (model of hw/AtumVexii/src/rtl/atum_vexii.v): a rising edge of
// PIO output bit 3 (0x9401_0000, mask 0x8) starts, after +srst_delay cycles
// (default 3: PIO data register, srst_prev/srst_active registers, reset
// bridge), a reset pulse of +srst_hold cycles (default 65536 = 2^16 as in
// the RTL). At the start of the reset every peripheral model is reset
// (PIO output 0, UART registers and FIFOs, outstanding pBus/mBus
// transactions dropped), the UART characters not yet sent are lost. The
// SDRAM content is kept (the controller only re-runs its power-up sequence,
// the pulse of 524 us is far below the 64 ms retention) unless
// +srst_clear_ddr. The on-chip ROM/RAM is kept. Edges while a reset is
// pending or active are ignored.
//   +srst_delay=<n> +srst_hold=<n> +srst_clear_ddr
//   +srst_reload_ddr     at the start of each SoC reset write the +ddr_load
//                        images into the SDRAM model again (the board flow
//                        after a reboot: the boot ROM receives the image
//                        again; test-opensbi-reboot with the stub ROM)
//   +srst_max=<n>        more than n SoC resets -> FAIL (default 4)
//
// Protocol checks on the masters (always on): VALID held until READY with a
// stable payload (AR/AW/W on both buses), W beat count vs AWLEN and WLAST,
// AxSIZE = 2, AxBURST = INCR/WRAP, INCR bursts inside a 4 KB page, ID bits
// [3:2] = 0, constant AxCACHE/AxPROT/AxLOCK.
//
// Exit code: 0 = PASS, 1 = FAIL. Testbench messages go to stderr as
// "[TB] ..."; the console (UART TX + simctl putc) goes to stdout.

#include <algorithm>
#include <cstdarg>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <fstream>
#include <map>
#include <memory>
#include <random>
#include <string>
#include <unordered_map>
#include <vector>

#include "Vvexii_axi.h"
#include "verilated.h"
#include "verilated_fst_c.h"

static uint64_t g_cycle = 0;

#define TBLOG(...) do { fprintf(stderr, "[TB] %10llu: ", (unsigned long long)g_cycle); \
                        fprintf(stderr, __VA_ARGS__); fputc('\n', stderr); } while (0)

// ---------------------------------------------------------------------------
// Plusargs
// ---------------------------------------------------------------------------
static int g_argc;
static char **g_argv;

static bool parg_flag(const char *name)
{
    std::string p = std::string("+") + name;
    for (int i = 1; i < g_argc; i++)
        if (p == g_argv[i] || std::string(g_argv[i]).rfind(p + "=", 0) == 0)
            return true;
    return false;
}

static bool parg_str(const char *name, std::string &out)
{
    std::string p = std::string("+") + name + "=";
    for (int i = 1; i < g_argc; i++)
        if (std::string(g_argv[i]).rfind(p, 0) == 0) {
            out = std::string(g_argv[i]).substr(p.size());
            return true;
        }
    return false;
}

static std::vector<std::string> parg_all(const char *name)
{
    std::vector<std::string> v;
    std::string p = std::string("+") + name + "=";
    for (int i = 1; i < g_argc; i++)
        if (std::string(g_argv[i]).rfind(p, 0) == 0)
            v.push_back(std::string(g_argv[i]).substr(p.size()));
    return v;
}

static uint64_t parg_u64(const char *name, uint64_t def)
{
    std::string s;
    if (!parg_str(name, s)) return def;
    return strtoull(s.c_str(), nullptr, 0);
}

static std::vector<uint8_t> read_file(const std::string &path)
{
    std::ifstream f(path, std::ios::binary);
    if (!f) { TBLOG("cannot open %s", path.c_str()); exit(1); }
    return std::vector<uint8_t>((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());
}

// ---------------------------------------------------------------------------
// Memory map and memories
// ---------------------------------------------------------------------------
static const uint32_t ROM_BASE = 0x00000000, ROM_SIZE = 32 * 1024;
static const uint32_t DDR_BASE = 0x80000000, DDR_SIZE = 64u * 1024 * 1024;
static const uint32_t UART_BASE = 0x92000000, UART_SPAN = 0x200;
static const uint32_t PIO_IN_BASE = 0x94000000, PIO_OUT_BASE = 0x94010000, PIO_SPAN = 0x10;
static const uint32_t SIMCTL_BASE = 0x9F000000;

static std::vector<uint8_t> g_rom(ROM_SIZE, 0);

struct SparseRam {
    std::unordered_map<uint32_t, std::unique_ptr<uint8_t[]>> pages;
    uint8_t *page(uint32_t off) {
        auto &p = pages[off >> 12];
        if (!p) { p.reset(new uint8_t[4096]); memset(p.get(), 0xCC, 4096); }
        return p.get();
    }
    uint8_t rd8(uint32_t off) { return page(off)[off & 4095]; }
    uint32_t rd32(uint32_t off) { uint32_t v; memcpy(&v, page(off) + (off & 4095), 4); return v; }
    void wr8(uint32_t off, uint8_t v) { page(off)[off & 4095] = v; }
};
static SparseRam g_ddr;

static std::mt19937 g_rng(1);
static bool g_jitter = false;
static bool jit_stall(int pct) { return g_jitter && (int)(g_rng() % 100) < pct; }
static int jit_delay(int maxd) { return g_jitter ? (int)(g_rng() % (maxd + 1)) : 0; }

static uint64_t g_bus_log = 0;
static void bus_log(const char *fmt, uint32_t a, uint32_t b, uint32_t c, uint32_t d = 0)
{
    if (!g_bus_log) return;
    g_bus_log--;
    fprintf(stderr, "[TB] %10llu: ", (unsigned long long)g_cycle);
    fprintf(stderr, fmt, a, b, c, d);
    fputc('\n', stderr);
}

// ---------------------------------------------------------------------------
// Console (UART TX + simctl putc)
// ---------------------------------------------------------------------------
static std::string g_con;
static FILE *g_txlog = nullptr;
static bool g_echo = true;

static void con_putc(char c)
{
    g_con.push_back(c);
    if (g_echo) { fputc(c, stdout); fflush(stdout); }
    if (g_txlog) { fputc(c, g_txlog); fflush(g_txlog); }
}

// ---------------------------------------------------------------------------
// altera_16550_uart register model (register map from the IP's
// altera_16550_uart.svd, Quartus 26.3). Index = byte offset / 4:
//   0 RBR (R) / THR (W) / DLL (DLAB)   1 IER / DLH (DLAB)
//   2 IIR (R) / FCR (W)                3 LCR (bit 7 = DLAB)
//   4 MCR   5 LSR (reset 0x60)   6 MSR   7 SCR
//   0x40 AFR   0x41 TX_LOW (stored only, FIFO_WATERMARK = 0 in the system)
// FIFOs: depth 32 when FCR.FIFOE = 1, else 1; a change of FIFOE resets
// both FIFOs. RX trigger FCR[7:6] = 1 / 1/4 / 1/2 / full-2 characters.
// Interrupt (intr) is a LEVEL, highest priority first:
//   RLS  (IER bit 2): LSR overrun                      IIR 0x6, LSR read clears
//   RDA  (IER bit 0): RX count >= trigger              IIR 0x4
//   CTI  (IER bit 0): RX not empty, no RX push/read
//                     for 4 character times            IIR 0xC
//   THRE (IER bit 1): TX FIFO empty; set on the empty edge and when ETBEI is
//                     enabled with an empty FIFO; cleared by an IIR read that
//                     reports it or by a THR write     IIR 0x2
// IIR bits [7:6] = 11 with FIFOs enabled. MSR: modem inputs tied in the top
// level (CTS, DSR, DCD asserted, RI inactive) -> 0xB0. Line rate:
// 16 x (DLH:DLL) clocks per bit, character time 16 x divisor x (start +
// data + parity + stop bits), taken from the registers at the start of
// every character (TX) / every host byte (RX), unless +tx_cycles/+rx_cycles
// fix it.
// ---------------------------------------------------------------------------
struct Uart16550 {
    static constexpr unsigned FIFO_DEPTH = 32;
    std::deque<uint8_t> rxf, txf;
    uint8_t ier = 0, lcr = 0, mcr = 0, scr = 0, dll = 0, dlm = 0, fcr = 0;
    uint32_t afr = 0, tx_low = 0;
    bool fifo_en = false, oe = false, thre_ip = false;
    int tx_shift = -1;
    uint64_t tx_busy = 0, tx_cycles = 0, last_rx_act = 0;   // tx_cycles 0 = from the divisor
    static constexpr uint64_t DEF_CHAR = 1600;             // before a divisor is programmed
    uint64_t rx_overruns = 0, pops = 0, irq_rises = 0, tx_drops = 0;
    uint64_t tx_chars = 0, tx_min = ~0ull, tx_max = 0;   // character times used for TX
    unsigned div_logged = 0; uint64_t div_changes = 0;
    // RX pop statistics while stat_on (payload window of the host model)
    bool stat_on = false;
    uint64_t stat_pops = 0, first_pop = 0, last_pop = 0, max_gap = 0, max_fill = 0;
    bool irq = false;

    unsigned divisor() const { return (unsigned)dlm << 8 | dll; }
    unsigned char_bits() const {   // start + data + parity + stop (1.5 stop bits counted as 2)
        return 1 + 5 + (lcr & 3) + ((lcr & 8) ? 1 : 0) + ((lcr & 4) ? 2 : 1);
    }
    uint64_t line_char() const { return divisor() ? 16ull * divisor() * char_bits() : DEF_CHAR; }
    uint64_t char_cycles() const { return tx_cycles ? tx_cycles : line_char(); }
    unsigned trigger() const {
        static const unsigned t[4] = {1, FIFO_DEPTH / 4, FIFO_DEPTH / 2, FIFO_DEPTH - 2};
        return fifo_en ? t[fcr >> 6] : 1;
    }
    unsigned depth() const { return fifo_en ? FIFO_DEPTH : 1; }
    bool cti() const { return fifo_en && !rxf.empty() && g_cycle - last_rx_act > 4 * char_cycles(); }
    uint8_t lsr() const {
        bool temt = txf.empty() && tx_shift < 0;
        return (rxf.empty() ? 0 : 1) | (oe ? 2 : 0) | (txf.empty() ? 0x20 : 0) | (temt ? 0x40 : 0);
    }
    uint8_t iir_id() const {
        if ((ier & 4) && oe) return 0x6;
        if ((ier & 1) && rxf.size() >= trigger()) return 0x4;
        if ((ier & 1) && cti()) return 0xC;
        if ((ier & 2) && thre_ip) return 0x2;
        return 0x1;
    }
    bool rx_push(uint8_t b) {
        last_rx_act = g_cycle;
        if (rxf.size() >= depth()) { oe = true; rx_overruns++; TBLOG("UART16550 RX OVERRUN (byte 0x%02x lost)", b); return false; }
        rxf.push_back(b);
        if (stat_on) max_fill = std::max<uint64_t>(max_fill, rxf.size());
        return true;
    }
    uint32_t read(uint32_t idx) {
        bool dlab = lcr & 0x80;
        switch (idx) {
        case 0:
            if (dlab) return dll;
            last_rx_act = g_cycle;
            if (rxf.empty()) return 0;
            {
                uint8_t b = rxf.front(); rxf.pop_front(); pops++;
                if (stat_on) {
                    if (stat_pops == 0) first_pop = g_cycle;
                    else max_gap = std::max(max_gap, g_cycle - last_pop);
                    last_pop = g_cycle; stat_pops++;
                }
                return b;
            }
        case 1: return dlab ? dlm : ier;
        case 2: {
            uint8_t id = iir_id();
            if (id == 0x2) thre_ip = false;
            return (fifo_en ? 0xC0 : 0) | id;
        }
        case 3: return lcr;
        case 4: return mcr;
        case 5: { uint8_t v = lsr(); oe = false; return v; }
        case 6: return 0xB0;            // CTS, DSR, DCD asserted
        case 7: return scr;
        case 0x40: return afr;
        case 0x41: return tx_low;
        default: return 0;
        }
    }
    void write(uint32_t idx, uint8_t v) {
        bool dlab = lcr & 0x80;
        switch (idx) {
        case 0:
            if (dlab) { dll = v; break; }
            thre_ip = false;
            if (txf.size() < depth()) txf.push_back(v);
            else { tx_drops++; TBLOG("UART16550 TX FIFO full, byte 0x%02x dropped", v); }
            break;
        case 1:
            if (dlab) { dlm = v; break; }
            if ((v & 2) && !(ier & 2) && txf.empty()) thre_ip = true;   // ETBEI with an empty THR
            ier = v & 0x0F;
            break;
        case 2: {
            bool en = v & 1;
            if (en != fifo_en) { rxf.clear(); txf.clear(); }
            fifo_en = en;
            fcr = v & 0xC9;
            if (v & 2) rxf.clear();
            if (v & 4) txf.clear();
            break;
        }
        case 3: {
            bool log = (lcr & 0x80) && !(v & 0x80);
            lcr = v;
            if (log) {
                if (div_logged != divisor()) div_changes++;
                div_logged = divisor();
                TBLOG("UART16550: divisor %u, LCR 0x%02x, %llu cycles/char%s", divisor(), v,
                      (unsigned long long)char_cycles(), tx_cycles ? " (fixed by +tx_cycles)" : "");
            }
            break;
        }
        case 4: mcr = v; break;
        case 7: scr = v; break;
        case 0x40: afr = v & 1; break;
        case 0x41: tx_low = v; break;
        default: break;
        }
    }
    // SoC reset: registers and FIFOs (statistics kept); returns the TX
    // characters lost (FIFO + the one being shifted out)
    size_t soc_reset() {
        size_t lost = txf.size() + (tx_shift >= 0 ? 1 : 0);
        rxf.clear(); txf.clear();
        ier = lcr = mcr = scr = dll = dlm = fcr = 0;
        afr = tx_low = 0;
        fifo_en = oe = thre_ip = false;
        tx_shift = -1; tx_busy = 0; irq = false;
        return lost;
    }
    void tick() {
        if (tx_shift >= 0 && --tx_busy == 0) { con_putc((char)tx_shift); tx_shift = -1; }
        if (tx_shift < 0 && !txf.empty()) {
            tx_shift = txf.front(); txf.pop_front();
            tx_busy = char_cycles();
            tx_chars++; tx_min = std::min(tx_min, tx_busy); tx_max = std::max(tx_max, tx_busy);
            if (txf.empty()) thre_ip = true;            // FIFO became empty
        }
        bool n = iir_id() != 0x1;
        if (n && !irq) irq_rises++;
        irq = n;
    }
};
static Uart16550 g_u16;

static void uart_stat(bool on) { g_u16.stat_on = on; }

// ---------------------------------------------------------------------------
// SoC reset request, see the header
// ---------------------------------------------------------------------------
static uint64_t g_srst_delay = 3, g_srst_hold = 65536;
static uint64_t g_srst_start_at = 0;     // cycle the reset starts (0 = none pending)
static uint64_t g_srst_release_at = 0;   // cycle aresetn is released (0 = not in reset)
static unsigned g_soc_resets = 0;

// ---------------------------------------------------------------------------
// altera_avalon_pio: input (3 bits) and output (4 bits) instances
// ---------------------------------------------------------------------------
struct Pio {
    uint32_t in = 0x4, out = 0;
    uint64_t rd_in = 0, rd_out = 0, wr_out = 0;
    uint32_t read_in(uint32_t off) { rd_in++; return (off & 0xC) == 0 ? (in & 7) : 0; }
    uint32_t read_out(uint32_t off) {
        if ((off & 0xC) != 0) return 0;
        rd_out++; TBLOG("PIO_OUT read -> 0x%x", out); return out;
    }
    void write_out(uint32_t off, uint32_t v) {
        if ((off & 0xC) != 0) return;   // output-only PIO: only the data register
        wr_out++;
        TBLOG("PIO_OUT write 0x%08x (LED[3:1]=0x%x, soft reset bit 3=%u)", v, v & 7, (v >> 3) & 1);
        if ((v & 8) && !(out & 8)) {
            if (g_srst_start_at || g_srst_release_at)
                TBLOG("PIO_OUT bit 3 rising edge ignored: SoC reset already pending/active");
            else {
                g_srst_start_at = g_cycle + (g_srst_delay ? g_srst_delay : 1);
                TBLOG("PIO_OUT bit 3 rising edge: SoC reset request, reset starts at cycle %llu",
                      (unsigned long long)g_srst_start_at);
            }
        }
        out = v & 0xF;
    }
    void soc_reset() { out = 0; }
};
static Pio g_pio;

// ---------------------------------------------------------------------------
// intel_mailbox_client (step E6.2) at 0x9600_0000 and an SDM model with the
// configuration QSPI flash behind it.
//
// Client side: register behaviour of the IP core
// ($QUARTUS_ROOTDIR/../ip/altera/pgm/altera_s10_mailbox_client/
// altera_s10_mailbox_client_core.sv, Quartus 26.3), CSR word address [3:0]:
//   0x00 CMD   W  command word; the first word after reset / after an EOP
//                 write is the start of a packet (SOP)
//   0x04 EOP   W  last word of a packet
//                 CMD/EOP writes wait (Avalon waitrequest, here: the AXI B
//                 response is held back) while the command FIFO is full
//   0x08 R  free entries of the command FIFO (CMD_FIFO_DEPTH - fill level)
//   0x0C/0x10  urgent FIFO, not present (HAS_URGENT 0): read 0
//   0x14 R  RSP_DATA: pops the head of the response FIFO. Reading an empty
//           FIFO sets the sticky ISR bit 9 (and is counted as a violation)
//   0x18 R  {fill level[29:0], EOP of the head word, SOP of the head word}
//   0x1C RW IER bits 0,1,3..9   0x20 R ISR (see below)
//   0x24/0x28 RW TIMER1/TIMER2 {enable, period[30:0]} (reset 0x07FFFFFF;
//           written 0 -> 0x07FFFFFF). Stored and read back; the timeouts
//           themselves are not modelled (TB log when software enables one)
//   0x2C..0x3C read 0
// ISR: [0] response FIFO not empty, [1] command FIFO not full, [3] command
// invalid (0), [4] EOP timeout (0), [5] backpressure timeout (0), [8] write
// to a full command FIFO (cannot happen: writes wait), [9] read of the
// empty response FIFO (sticky until reset). irq = |(ISR & IER) (level).
// Depths: system.tcl CMD_FIFO_DEPTH 16, RSP_FIFO_DEPTH 1024 (+mbx_cmd_depth,
// +mbx_rsp_depth).
//
// SDM side: takes command words from the command FIFO one per cycle while
// it is idle, executes a packet at its EOP and streams the response
// (header, then the data words) into the response FIFO; a full response
// FIFO stalls it (backpressure). Timing: the header +mbx_cmd_lat cycles
// after the EOP (default 400), then one data word every +mbx_word_lat
// cycles (default 16, i.e. about 31 MB/s at 125 MHz; the board is expected
// at 2..10 MB/s = +mbx_word_lat=50..250). The next command is taken only
// after the last response word is in the FIFO.
// Packet: header id[27:24] | len[22:12] | indirect[11] | cmd[10:0]
// (client [31:28]); response header = command header bits [31:24] |
// rsp len << 12 | error code. Commands (Intel HAL
// intel_mailbox_client_flash.{h,c}):
//   0x32 QSPI_OPEN     len 0          -> 0 words
//   0x33 QSPI_CLOSE    len 0          -> 0 words
//   0x34 QSPI_SET_CS   len 1 (arg 0)  -> 0 words
//   0x35 QSPI_READ_DEVICE_REG  len 2 (flash opcode, byte count 1..8)
//                                     -> ceil(count / 4) words; opcode
//                                     0x9F / 0xAF: MT25QU128 ID 20 BB 18
//   0x3A QSPI_READ     len 2 (byte offset, word count) -> count words,
//                      flash byte 4k+i in bits [8i+7:8i] of word k
//   anything else      INVALID_COMMAND
// Error codes (not in the Quartus installation; values assumed from the
// public SDM mailbox documentation, the ROM must only rely on != 0):
//   0x001 INVALID_COMMAND       unknown command code
//   0x004 INVALID_PARAMETERS    READ: offset not 4-byte aligned, word count
//                               0 or > +mbx_max_words (default 1024 as
//                               in the HAL; 256 models an SDM / fabric
//                               stream endpoint with a lower limit),
//                               range beyond the flash; SET_CS arg != 0;
//                               READ_DEVICE_REG byte count 0 or > 8
//   0x006 INVALID_LENGTH        header length != words received
//   +mbx_err_noopen (0x3FF)     READ / SET_CS / READ_DEVICE_REG / CLOSE
//                               without OPEN
//   +mbx_err_reopen (0x1FF)     second OPEN while open (+mbx_reopen_ok:
//                               accepted)
// The SDM keeps the flash "open" state over a SoC (fabric) reset; the
// client FIFOs and a response in flight are cleared by it.
//   +mbx_need_cs   READ without SET_CS after OPEN -> +mbx_err_noopen
//                  (default: accepted, TB log)
//
// Flash: +flash_size (default 16 MiB, MT25QU128) filled with 0xFF;
// +flash=<file>[@<offset>] (repeatable) loads binaries.
// Fault injection (+mbx_fault=<spec>, repeatable; <cmd> = open, close,
// set_cs, read, devreg; <n> = 1-based occurrence of that command, 0 = all):
//   err:<cmd>:<n>:<code>   the command is answered with error <code>
//   drop:<cmd>:<n>         no response at all (the SDM goes idle again)
//   hang:<cmd>:<n>         no response and the SDM takes no further command
//   short:<cmd>:<n>        READ: the response announces and carries one word
//                          less than requested
//   cut:<cmd>:<n>          READ: the header announces all words, only the
//                          first half is delivered, then the SDM goes idle
//                          (response stalls in the middle)
// +mbx_flip=<flash offset>  repeatable: QSPI_READ returns that flash byte
//                           with bit 0 inverted (transfer corruption)
// +mbx_preopen           the SDM starts with the flash already OPEN for
//                        this client (e.g. a reset in the middle of an
//                        earlier load)
// +mbx_off               no slave at 0x9600_0000 (DECERR, as without the
//                        mailbox in the PD system)
// +mbx_irq=<n>           drive irq[n+1] (PD IRQ n) with the client irq
//                        (system.tcl: PD IRQ 2)
// +mbx_log=<n>           log the first n commands (default 64)
// ---------------------------------------------------------------------------
static const uint32_t MBX_BASE = 0x96000000, MBX_SPAN = 0x40;

struct MbxFault { std::string kind; int cmd; unsigned n; uint32_t code; };

struct Mailbox {
    // configuration
    bool present = true;
    unsigned cmd_depth = 16, rsp_depth = 1024, max_words = 1024;
    uint64_t cmd_lat = 400, word_lat = 16;
    uint32_t err_noopen = 0x3FF, err_reopen = 0x1FF;
    bool reopen_ok = false, need_cs = false;
    unsigned log_left = 64;
    std::vector<uint8_t> flash;
    std::vector<uint32_t> flips;
    std::vector<MbxFault> faults;
    int irq_pd = -1;
    // client
    struct W { uint32_t d; bool sop, eop; };
    std::deque<W> cmdf, rspf;
    bool sop_en = true;
    uint32_t ier = 0, timer1 = 0x07FFFFFF, timer2 = 0x07FFFFFF;
    bool st_rd_empty = false;
    bool irq = false;
    // SDM
    std::vector<uint32_t> pkt;            // packet being received
    std::deque<uint32_t> out;             // response words still to push
    bool busy = false, hung = false, out_sop_pending = false;
    uint64_t next_push = 0;
    bool open = false, cs_set = false;
    // statistics
    uint64_t n_cmd = 0, n_open = 0, n_close = 0, n_cs = 0, n_read = 0, n_devreg = 0, n_other = 0;
    uint64_t n_err = 0, n_drop = 0, rd_words = 0, max_rd_words = 0, n_rd_empty = 0, n_wr_stall = 0;
    uint64_t n_cmd_rsp_pending = 0, n_bad_len = 0, n_close_wr = 0, n_open_wr = 0;
    uint64_t rd_min = ~0ull, rd_max = 0, open_at_cycle = 0, close_at_cycle = 0, first_cmd_at = 0;
    uint64_t rsp_max_fill = 0, cmd_max_fill = 0;
    uint64_t occ[5] = {0, 0, 0, 0, 0};
    std::vector<std::string> seq;         // command sequence (names), first 4096
    uint64_t n_flipped = 0;
    // QSPI_READ per requested word count: answered OK / with an error code /
    // hit by a drop, hang, short or cut fault
    struct RdCnt { uint64_t ok = 0, err = 0, fault = 0; };
    std::map<uint32_t, RdCnt> rd_hist;

    static int cmd_idx(uint32_t c) {
        switch (c) { case 0x32: return 0; case 0x33: return 1; case 0x34: return 2; case 0x3A: return 3; case 0x35: return 4; default: return -1; }
    }
    static int name_idx(const std::string &s) {
        if (s == "open") return 0; if (s == "close") return 1; if (s == "set_cs") return 2;
        if (s == "read") return 3; if (s == "devreg") return 4; return -1;
    }
    static const char *cmd_name(uint32_t c) {
        switch (c) { case 0x32: return "OPEN"; case 0x33: return "CLOSE"; case 0x34: return "SET_CS"; case 0x3A: return "READ";
                     case 0x35: return "READ_DEVICE_REG"; default: return "?"; }
    }
    uint32_t isr() const {
        return (rspf.empty() ? 0 : 1) | (cmdf.size() < cmd_depth ? 2 : 0) | (st_rd_empty ? 0x200 : 0);
    }
    bool can_write(uint32_t off) const {
        uint32_t r = off & 0x3C;
        return !((r == 0x00 || r == 0x04) && cmdf.size() >= cmd_depth);
    }
    uint64_t n_acc = 0;
    uint32_t read(uint32_t off) {
        n_acc++;
        switch (off & 0x3C) {
        case 0x08: return cmd_depth - (uint32_t)cmdf.size();
        case 0x14:
            if (rspf.empty()) {
                st_rd_empty = true; n_rd_empty++;
                if (n_rd_empty <= 10) TBLOG("MBX VIOLATION: RSP_DATA read with an empty response FIFO (ISR bit 9 set)");
                return 0;
            } else {
                uint32_t v = rspf.front().d; rspf.pop_front(); return v;
            }
        case 0x18:
            if (rspf.empty()) return 0;
            return (uint32_t)rspf.size() << 2 | (rspf.front().eop ? 2 : 0) | (rspf.front().sop ? 1 : 0);
        case 0x1C: return ier;
        case 0x20: return isr();
        case 0x24: return timer1;
        case 0x28: return timer2;
        default: return 0;
        }
    }
    void write(uint32_t off, uint32_t v) {
        n_acc++;
        switch (off & 0x3C) {
        case 0x00: case 0x04: {
            bool eop = (off & 0x3C) == 0x04;
            if (cmdf.size() >= cmd_depth) { n_wr_stall++; return; }   // cannot happen: can_write() holds the write
            if (sop_en) {
                if (!first_cmd_at) first_cmd_at = g_cycle;
                if (!rspf.empty() || busy) {
                    n_cmd_rsp_pending++;
                    TBLOG("MBX: new command 0x%08x written while %zu response word(s) are unread / the SDM is busy (%d)",
                          v, rspf.size(), (int)busy);
                }
            }
            if (eop) {
                // count CLOSE/OPEN packets as written by software (even if the SDM never answers)
                uint32_t hdr = sop_en ? v : 0;
                if (!sop_en) { for (auto it = cmdf.rbegin(); it != cmdf.rend(); ++it) if (it->sop) { hdr = it->d; break; }
                               if (!hdr && !pkt.empty()) hdr = pkt[0]; }
                if ((hdr & 0x7FF) == 0x33) n_close_wr++;
                if ((hdr & 0x7FF) == 0x32) n_open_wr++;
            }
            cmdf.push_back({v, sop_en, eop});
            cmd_max_fill = std::max<uint64_t>(cmd_max_fill, cmdf.size());
            sop_en = eop;
            break;
        }
        case 0x1C: ier = v & 0x3FB; break;
        case 0x24: case 0x28: {
            uint32_t &t = (off & 0x3C) == 0x24 ? timer1 : timer2;
            t = (v & 0x80000000u) | ((v & 0x7FFFFFFF) ? (v & 0x7FFFFFFF) : 0x07FFFFFF);
            if (v & 0x80000000u) TBLOG("MBX: TIMER%d enabled (0x%08x): timeouts are not modelled", (off & 0x3C) == 0x24 ? 1 : 2, v);
            break;
        }
        default: break;
        }
    }
    const MbxFault *fault_for(uint32_t c) {
        int ci = cmd_idx(c);
        if (ci < 0) return nullptr;
        for (auto &f : faults) if (f.cmd == ci && (f.n == 0 || f.n == occ[ci])) return &f;
        return nullptr;
    }
    void respond(uint32_t hdr, uint32_t err, const std::vector<uint32_t> &data) {
        out.clear();
        out.push_back((hdr & 0xFF000000u) | ((uint32_t)data.size() & 0x7FF) << 12 | (err & 0x7FF));
        for (auto d : data) out.push_back(d);
        next_push = g_cycle + (cmd_lat ? cmd_lat : 1);
        if (err) n_err++;
    }
    void execute() {
        uint32_t hdr = pkt[0], c = hdr & 0x7FF, len = (hdr >> 12) & 0x7FF;
        std::vector<uint32_t> args(pkt.begin() + 1, pkt.end());
        n_cmd++;
        int ci = cmd_idx(c);
        if (ci >= 0) occ[ci]++;
        switch (c) { case 0x32: n_open++; break; case 0x33: n_close++; break; case 0x34: n_cs++; break;
                     case 0x3A: n_read++; break; case 0x35: n_devreg++; break; default: n_other++; break; }
        if (seq.size() < 4096) seq.push_back(cmd_name(c));
        bool lg = log_left > 0;
        if (lg) log_left--;
        std::vector<uint32_t> data;
        uint32_t err = 0;
        const MbxFault *f = fault_for(c);
        auto noopen = [&]() { if (!open) { err = err_noopen; return true; } return false; };
        if (args.size() != len) { err = 0x006; n_bad_len++; }
        else switch (c) {
        case 0x32:
            if (open && !reopen_ok) err = err_reopen;
            else { open = true; cs_set = false; open_at_cycle = g_cycle; }
            break;
        case 0x33:
            if (!noopen()) { open = false; cs_set = false; close_at_cycle = g_cycle; }
            break;
        case 0x34:
            if (!noopen()) { if (args[0] != 0) err = 0x004; else cs_set = true; }
            break;
        case 0x35:
            if (!noopen()) {
                uint32_t nb = args[1];
                if (nb == 0 || nb > 8) err = 0x004;
                else {
                    uint8_t id[8] = {0};
                    if (args[0] == 0x9F || args[0] == 0xAF) { id[0] = 0x20; id[1] = 0xBB; id[2] = 0x18; id[3] = 0x10; }
                    for (uint32_t k = 0; k < (nb + 3) / 4; k++) {
                        uint32_t w = 0;
                        for (uint32_t b = 0; b < 4 && 4 * k + b < nb; b++) w |= (uint32_t)id[4 * k + b] << (8 * b);
                        data.push_back(w);
                    }
                }
            }
            break;
        case 0x3A:
            if (!noopen()) {
                uint32_t off = args[0], n = args[1];
                if (need_cs && !cs_set) err = err_noopen;
                else if ((off & 3) || n == 0 || n > max_words || (uint64_t)off + 4ull * n > flash.size()) err = 0x004;
                else {
                    if (!cs_set && n_read == 1) TBLOG("MBX: QSPI_READ without QSPI_SET_CS after OPEN (accepted)");
                    if (f && f->kind == "short") n--;
                    if (f && f->kind == "cut") cut_to = n / 2 + 1;   // header + n/2 words
                    for (uint32_t k = 0; k < n; k++) { uint32_t w; memcpy(&w, &flash[off + 4 * k], 4); data.push_back(w); }
                    for (auto fo : flips)
                        if (fo >= off && fo < off + 4 * n) { data[(fo - off) / 4] ^= 1u << (8 * ((fo - off) & 3)); n_flipped++; }
                    rd_words += n; max_rd_words = std::max<uint64_t>(max_rd_words, args[1]);
                    rd_min = std::min<uint64_t>(rd_min, off); rd_max = std::max<uint64_t>(rd_max, (uint64_t)off + 4ull * args[1]);
                }
            }
            break;
        default: err = 0x001; break;
        }
        if (f && f->kind == "err") { err = f->code; data.clear(); }
        if (c == 0x3A && args.size() == 2) {
            RdCnt &h = rd_hist[args[1]];
            if (err) h.err++;
            else if (f) h.fault++;
            else h.ok++;
        }
        if (lg) {
            std::string a;
            for (auto x : args) { char b[16]; snprintf(b, sizeof b, " 0x%x", x); a += b; }
            TBLOG("MBX cmd #%llu %s (0x%03x, id %u, len %u, args%s) -> err 0x%03x, %zu word(s)%s",
                  (unsigned long long)n_cmd, cmd_name(c), c, (hdr >> 24) & 0xF, len, a.empty() ? " -" : a.c_str(), err, data.size(),
                  f ? (" [fault " + f->kind + "]").c_str() : "");
        }
        if (f && (f->kind == "drop" || f->kind == "hang")) {
            n_drop++;
            TBLOG("MBX fault: no response to %s #%llu%s", cmd_name(c), (unsigned long long)occ[ci],
                  f->kind == "hang" ? ", SDM hangs (no further command is taken)" : "");
            if (f->kind == "hang") { hung = true; busy = true; } else busy = false;
            return;
        }
        respond(hdr, err, data);
        if (cut_to) {
            TBLOG("MBX fault: response of %s #%llu announces %zu words, only %zu are delivered", cmd_name(c),
                  (unsigned long long)occ[ci], data.size(), (size_t)cut_to - 1);
            while (out.size() > cut_to) out.pop_back();
            out_cut = true; cut_to = 0;
        }
    }
    size_t cut_to = 0;
    bool out_cut = false;
    void tick() {
        if (!present) return;
        if (busy && !hung) {
            if (out.empty()) busy = false;
            else if (g_cycle >= next_push && rspf.size() < rsp_depth) {
                W w{out.front(), false, out.size() == 1 && !out_cut};
                if (out.size() == 1) out_cut = false;
                w.sop = out_sop_pending; out_sop_pending = false;
                rspf.push_back(w); out.pop_front();
                rsp_max_fill = std::max<uint64_t>(rsp_max_fill, rspf.size());
                next_push = g_cycle + (word_lat ? word_lat : 1);
                if (out.empty()) busy = false;
            }
        } else if (!busy && !hung && !cmdf.empty()) {
            W w = cmdf.front(); cmdf.pop_front();
            if (w.sop) pkt.clear();
            pkt.push_back(w.d);
            if (w.eop) {
                busy = true; out_sop_pending = true;
                execute();
                pkt.clear();
            }
        }
        bool n = (isr() & ier) != 0;
        irq = n;
    }
    void soc_reset() {
        cmdf.clear(); rspf.clear(); out.clear(); pkt.clear();
        sop_en = true; ier = 0; timer1 = timer2 = 0x07FFFFFF; st_rd_empty = false; irq = false;
        if (!hung) busy = false;
        TBLOG("MBX: client reset (FIFOs cleared); SDM keeps QSPI %s", open ? "OPEN" : "closed");
    }
};
static Mailbox g_mbx;

// ---------------------------------------------------------------------------
// Testbench control
// ---------------------------------------------------------------------------
static bool g_finish = false;
static uint32_t g_finish_code = 0;
static uint32_t g_irq_level = 0;      // irq[31:2] from simctl

static uint32_t simctl_read(uint32_t off)
{
    switch (off & 0xFC) {
    case 0x08: return (uint32_t)g_cycle;
    case 0x18: return (uint32_t)g_u16.irq_rises;
    default: return 0;
    }
}

static void simctl_write(uint32_t off, uint32_t v)
{
    switch (off & 0xFC) {
    case 0x00: g_finish = true; g_finish_code = v; TBLOG("simctl finish code=%u", v); break;
    case 0x04: con_putc((char)(v & 0xFF)); break;
    case 0x0C: TBLOG("simctl value=0x%08x", v); break;
    case 0x10: TBLOG("simctl: UART RX byte 0x%02x injected", v & 0xFF); g_u16.rx_push(v & 0xFF); break;
    case 0x14:
        if ((v & ~3u) != g_irq_level) TBLOG("simctl: irq[31:2] level = 0x%08x", v & ~3u);
        g_irq_level = v & ~3u;
        break;
    default: break;
    }
}

// ---------------------------------------------------------------------------
// pBus address decoding (resp 0 OKAY, 3 DECERR)
// ---------------------------------------------------------------------------
static uint64_t g_p_decerr = 0;
static uint64_t g_rom_writes = 0;          // pBus writes into the ROM/RAM window
static uint32_t g_rom_guard = 0;           // writes below this address are a FAIL
static uint64_t g_rom_guard_viol = 0;
static uint32_t g_rom_text_end = 0;
static uint64_t g_win_ar = 0, g_win_ar_uart = 0, g_win_ar_text = 0, g_win_ar_romdata = 0,
                g_win_ar_other = 0, g_win_aw = 0;

static uint32_t pbus_read(uint32_t addr, int &resp)
{
    resp = 0;
    uint32_t a = addr & ~3u;
    if (a - ROM_BASE < ROM_SIZE) { uint32_t v; memcpy(&v, &g_rom[a - ROM_BASE], 4); return v; }
    if (a - UART_BASE < UART_SPAN) return g_u16.read((a - UART_BASE) >> 2);
    if (a - PIO_IN_BASE < PIO_SPAN) return g_pio.read_in(a - PIO_IN_BASE);
    if (a - PIO_OUT_BASE < PIO_SPAN) return g_pio.read_out(a - PIO_OUT_BASE);
    if (a - SIMCTL_BASE < 0x100) return simctl_read(a - SIMCTL_BASE);
    if (g_mbx.present && a - MBX_BASE < MBX_SPAN) return g_mbx.read(a - MBX_BASE);
    resp = 3;
    g_p_decerr++;
    TBLOG("pBus DECERR read 0x%08x", addr);
    return 0xDEC0DE1C;
}

static int pbus_write(uint32_t addr, uint32_t data, uint8_t strb)
{
    uint32_t a = addr & ~3u;
    if (a - ROM_BASE < ROM_SIZE) {
        for (int i = 0; i < 4; i++) if (strb & (1 << i)) g_rom[a - ROM_BASE + i] = data >> (8 * i);
        g_rom_writes++;
        if (a < g_rom_guard) {
            g_rom_guard_viol++;
            if (g_rom_guard_viol <= 10) TBLOG("ROM GUARD: write 0x%08x strb %x to 0x%08x below 0x%08x", data, strb, addr, g_rom_guard);
        }
        return 0;
    }
    if (a - UART_BASE < UART_SPAN) {
        if (strb) g_u16.write((a - UART_BASE) >> 2, data & 0xFF);   // no byteenable on the IP
        return 0;
    }
    if (a - PIO_IN_BASE < PIO_SPAN) return 0;   // input PIO: writes ignored
    if (a - PIO_OUT_BASE < PIO_SPAN) { g_pio.write_out(a - PIO_OUT_BASE, data); return 0; }
    if (a - SIMCTL_BASE < 0x100) { simctl_write(a - SIMCTL_BASE, data); return 0; }
    if (g_mbx.present && a - MBX_BASE < MBX_SPAN) { if (strb) g_mbx.write(a - MBX_BASE, data); return 0; }
    g_p_decerr++;
    TBLOG("pBus DECERR write 0x%08x data 0x%08x", addr, data);
    return 3;
}

// ---------------------------------------------------------------------------
// Master protocol checks
// ---------------------------------------------------------------------------
static uint64_t g_axi_viol = 0;

static void violation(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static void violation(const char *fmt, ...)
{
    g_axi_viol++;
    if (g_axi_viol > 20) return;
    va_list ap;
    va_start(ap, fmt);
    fprintf(stderr, "[TB] %10llu: AXI VIOLATION: ", (unsigned long long)g_cycle);
    vfprintf(stderr, fmt, ap);
    fputc('\n', stderr);
    va_end(ap);
}

// VALID must stay asserted with a stable payload until READY (AXI A3.2.1)
struct Hold {
    const char *ch;
    bool pend = false;
    uint64_t payload = 0;
    void check(bool valid, bool ready, uint64_t pl) {
        if (pend && !valid)
            violation("%s: VALID dropped before READY (payload 0x%llx)", ch, (unsigned long long)payload);
        else if (pend && pl != payload)
            violation("%s: payload changed while waiting for READY (0x%llx -> 0x%llx)", ch,
                      (unsigned long long)payload, (unsigned long long)pl);
        pend = valid && !ready;
        payload = pl;
    }
};

// ---------------------------------------------------------------------------
// pBus: AXI4-Lite slave
// ---------------------------------------------------------------------------
struct LiteRsp { int delay; uint32_t data; int resp; };

struct PBus {
    std::deque<LiteRsp> r, b;
    std::deque<uint32_t> aw;
    std::deque<std::pair<uint32_t, uint8_t>> w;
    int lat = 2;
    int aw_mode = 0;
    bool arready = false, awready = false, wready = false, rvalid = false, bvalid = false;
    uint64_t reads = 0, writes = 0, w_before_aw = 0;
    size_t max_r = 0;
    Hold h_ar{"pBus AR"}, h_aw{"pBus AW"}, h_w{"pBus W"};

    void drive(Vvexii_axi *t) {
        arready = r.size() < 2 && !jit_stall(30);
        awready = aw.size() < 2 && !jit_stall(30) && (aw_mode == 0 || w.size() > aw.size());
        wready = w.size() < 2 && !jit_stall(30);
        rvalid = !r.empty() && r.front().delay <= 0;
        bvalid = !b.empty() && b.front().delay <= 0;
        t->m_axi_periph_arready = arready;
        t->m_axi_periph_awready = awready;
        t->m_axi_periph_wready = wready;
        t->m_axi_periph_rvalid = rvalid;
        t->m_axi_periph_rdata = rvalid ? r.front().data : 0;
        t->m_axi_periph_rresp = rvalid ? r.front().resp : 0;
        t->m_axi_periph_bvalid = bvalid;
        t->m_axi_periph_bresp = bvalid ? b.front().resp : 0;
    }
    void sample(Vvexii_axi *t) {
        h_ar.check(t->m_axi_periph_arvalid, arready, t->m_axi_periph_araddr);
        h_aw.check(t->m_axi_periph_awvalid, awready, t->m_axi_periph_awaddr);
        h_w.check(t->m_axi_periph_wvalid, wready, ((uint64_t)t->m_axi_periph_wstrb << 32) | t->m_axi_periph_wdata);
        if (t->m_axi_periph_arvalid && arready) {
            uint32_t a = t->m_axi_periph_araddr;
            if (g_u16.stat_on) {
                g_win_ar++;
                if (a - UART_BASE < UART_SPAN) g_win_ar_uart++;
                else if (a - ROM_BASE < ROM_SIZE) { if (a < g_rom_text_end) g_win_ar_text++; else g_win_ar_romdata++; }
                else g_win_ar_other++;
            }
            int resp; uint32_t d = pbus_read(a, resp);
            bus_log("pBus AR 0x%08x -> 0x%08x resp %u", a, d, resp);
            r.push_back({lat - 1 + jit_delay(6), d, resp});
            max_r = std::max(max_r, r.size());
            reads++;
        }
        if (rvalid && t->m_axi_periph_rready) r.pop_front();
        bool aw_hs = t->m_axi_periph_awvalid && awready, w_hs = t->m_axi_periph_wvalid && wready;
        if (w_hs && !aw_hs && aw.size() <= w.size()) w_before_aw++;
        if (aw_hs) { aw.push_back(t->m_axi_periph_awaddr); if (g_u16.stat_on) g_win_aw++; }
        if (w_hs) w.push_back({t->m_axi_periph_wdata, t->m_axi_periph_wstrb});
        if (bvalid && t->m_axi_periph_bready) b.pop_front();
        while (!aw.empty() && !w.empty()) {
            // mailbox CMD/EOP: Avalon waitrequest while the command FIFO is full
            if (g_mbx.present && aw.front() - MBX_BASE < MBX_SPAN && !g_mbx.can_write(aw.front() - MBX_BASE)) {
                g_mbx.n_wr_stall++;
                break;
            }
            bus_log("pBus AW 0x%08x W 0x%08x strb %x", aw.front(), w.front().first, w.front().second);
            int resp = pbus_write(aw.front(), w.front().first, w.front().second);
            b.push_back({lat - 1 + jit_delay(6), 0, resp});
            aw.pop_front(); w.pop_front();
            writes++;
        }
    }
    void age() {
        if (!r.empty() && r.front().delay > 0) r.front().delay--;
        if (!b.empty() && b.front().delay > 0) b.front().delay--;
    }
    size_t soc_reset() {
        size_t n = r.size() + b.size() + aw.size() + w.size();
        r.clear(); b.clear(); aw.clear(); w.clear();
        arready = awready = wready = rvalid = bvalid = false;
        h_ar.pend = h_aw.pend = h_w.pend = false;
        return n;
    }
};

// ---------------------------------------------------------------------------
// mBus: AXI4 slave, SDR SDRAM behind the PD AXI4 -> Avalon path
// ---------------------------------------------------------------------------
static uint32_t beat_addr(uint32_t start, unsigned beat, int burst, int len)
{
    if (burst == 0) return start & ~3u;
    if (burst == 2) {
        uint32_t bytes = (len + 1) * 4;
        uint32_t base = start & ~(bytes - 1);
        return base + ((start - base + beat * 4) & (bytes - 1));
    }
    return (start & ~3u) + beat * 4;
}

static bool in_ddr(uint32_t a) { return a - DDR_BASE < DDR_SIZE; }

struct RBurst { std::vector<uint32_t> data; int id, resp; size_t beat = 0; int delay; uint32_t addr; };
struct WAddr { uint32_t addr; int len, burst, id; };
struct WBeat { uint32_t data; uint8_t strb; bool last; };
struct BRsp { int id, resp, delay; };

struct MBus {
    std::deque<RBurst> rq;
    std::deque<WAddr> awq;
    std::deque<WBeat> wq;
    std::deque<BRsp> bq;
    int lat = 12;
    int aw_mode = 0;
    bool w_needs_aw = false, r_ooo = false;
    int cur = -1;                         // index in rq of the burst being returned
    bool arready = false, awready = false, wready = false, rvalid = false, bvalid = false;
    uint64_t reads = 0, writes = 0, w_before_aw = 0, aw_after_wlast = 0, ooo = 0, decerr = 0;
    uint64_t ids_seen = 0, r_beats = 0, w_beats = 0;
    uint64_t multi_id_cycles = 0;         // cycles with read bursts of >= 2 IDs outstanding
    size_t max_rq = 0;
    Hold h_ar{"mBus AR"}, h_aw{"mBus AW"}, h_w{"mBus W"};

    void wbursts(size_t &done, size_t &started) const {
        done = 0; bool partial = false;
        for (auto &b : wq) { if (b.last) { done++; partial = false; } else partial = true; }
        started = done + (partial ? 1 : 0);
    }
    int pick() {
        if (cur >= 0) return cur;          // a started burst is returned to its end
        if (rq.empty()) return -1;
        if (!r_ooo) return rq.front().delay <= 0 ? 0 : -1;
        std::vector<int> cand; uint32_t seen = 0;
        for (size_t i = 0; i < rq.size(); i++) {
            uint32_t m = 1u << (rq[i].id & 31);
            if (seen & m) continue;
            seen |= m;
            if (rq[i].delay <= 0) cand.push_back((int)i);
        }
        if (cand.empty()) return -1;
        int c = cand[g_rng() % cand.size()];
        if (c != 0) ooo++;
        return c;
    }
    void drive(Vvexii_axi *t) {
        size_t done, started; wbursts(done, started);
        arready = rq.size() < 8 && !jit_stall(30);
        bool aw_ok = aw_mode == 0 || (aw_mode == 1 ? started > awq.size() : done > awq.size());
        awready = awq.size() < 8 && !jit_stall(30) && aw_ok;
        wready = wq.size() < 64 && !jit_stall(30) && (!w_needs_aw || !awq.empty());
        cur = pick();
        rvalid = cur >= 0 && !jit_stall(20);
        t->m_axi_mem_arready = arready;
        t->m_axi_mem_awready = awready;
        t->m_axi_mem_wready = wready;
        t->m_axi_mem_rvalid = rvalid;
        if (rvalid) {
            RBurst &rb = rq[cur];
            t->m_axi_mem_rdata = rb.data[rb.beat];
            t->m_axi_mem_rresp = rb.resp;
            t->m_axi_mem_rid = rb.id;
            t->m_axi_mem_rlast = rb.beat + 1 == rb.data.size();
        } else {
            t->m_axi_mem_rdata = 0; t->m_axi_mem_rresp = 0; t->m_axi_mem_rid = 0; t->m_axi_mem_rlast = 0;
        }
        bvalid = !bq.empty() && bq.front().delay <= 0;
        t->m_axi_mem_bvalid = bvalid;
        t->m_axi_mem_bid = bvalid ? bq.front().id : 0;
        t->m_axi_mem_bresp = bvalid ? bq.front().resp : 0;
    }
    void check_ax(const char *ch, uint32_t addr, int len, int size, int burst, int id, int cache, int prot, int lock) {
        if (size != 2) violation("%s: AxSIZE %d != 2 (32-bit), addr 0x%08x", ch, size, addr);
        if (burst != 1 && burst != 2) violation("%s: AxBURST %d unsupported, addr 0x%08x", ch, burst, addr);
        if (burst == 1 && ((addr & 0xFFF) + (len + 1) * 4) > 0x1000) violation("%s: INCR burst crosses 4 KB: addr 0x%08x len %d", ch, addr, len);
        if (burst == 2 && (len != 1 && len != 3 && len != 7 && len != 15)) violation("%s: WRAP len %d, addr 0x%08x", ch, len, addr);
        if (len > 15) violation("%s: len %d > 15 (maxBurst 16 declared in vexii_axi_hw.tcl), addr 0x%08x", ch, len, addr);
        if (id & 0xC) violation("%s: ID 0x%x uses bits [3:2], addr 0x%08x", ch, id, addr);
        if (cache != 3 || prot != 0 || lock != 0) violation("%s: AxCACHE/PROT/LOCK %d/%d/%d not constant, addr 0x%08x", ch, cache, prot, lock, addr);
        ids_seen |= 1ull << ((id & 15) + (ch[0] == 'A' && ch[1] == 'W' ? 16 : 0));
    }
    void sample(Vvexii_axi *t, uint64_t &first_ifetch, int ifetch_id) {
        h_ar.check(t->m_axi_mem_arvalid, arready,
                   ((uint64_t)t->m_axi_mem_arid << 48) | ((uint64_t)t->m_axi_mem_arlen << 40) |
                   ((uint64_t)t->m_axi_mem_arburst << 36) | ((uint64_t)t->m_axi_mem_arsize << 32) | t->m_axi_mem_araddr);
        h_aw.check(t->m_axi_mem_awvalid, awready,
                   ((uint64_t)t->m_axi_mem_awid << 48) | ((uint64_t)t->m_axi_mem_awlen << 40) |
                   ((uint64_t)t->m_axi_mem_awburst << 36) | ((uint64_t)t->m_axi_mem_awsize << 32) | t->m_axi_mem_awaddr);
        h_w.check(t->m_axi_mem_wvalid, wready,
                  ((uint64_t)t->m_axi_mem_wlast << 36) | ((uint64_t)t->m_axi_mem_wstrb << 32) | t->m_axi_mem_wdata);
        if (t->m_axi_mem_arvalid && arready) {
            uint32_t a = t->m_axi_mem_araddr; int len = t->m_axi_mem_arlen, bu = t->m_axi_mem_arburst, id = t->m_axi_mem_arid;
            check_ax("AR", a, len, t->m_axi_mem_arsize, bu, id, t->m_axi_mem_arcache, t->m_axi_mem_arprot, t->m_axi_mem_arlock);
            bus_log("mBus AR 0x%08x id %u len %u burst %u", a, id, len, bu);
            if (!first_ifetch && id == ifetch_id && in_ddr(a)) first_ifetch = g_cycle ? g_cycle : 1;
            RBurst rb; rb.id = id; rb.resp = 0; rb.addr = a;
            // +m_r_ooo: random extra first-beat latency 0..lat per burst (also
            // without +jitter), so that a younger burst of another ID can
            // become ready before an older one
            rb.delay = lat - 1 + jit_delay(24) + (r_ooo ? (int)(g_rng() % (unsigned)(lat + 1)) : 0);
            for (int i = 0; i <= len; i++) {
                uint32_t ba = beat_addr(a, i, bu, len);
                if (in_ddr(ba)) rb.data.push_back(g_ddr.rd32(ba - DDR_BASE));
                else { rb.data.push_back(0xDEC0DE1C); rb.resp = 3; }
            }
            if (rb.resp) { decerr++; TBLOG("mBus DECERR read 0x%08x len %d", a, len); }
            rq.push_back(std::move(rb));
            max_rq = std::max(max_rq, rq.size());
            reads++;
        }
        {
            uint32_t idm = 0;
            for (auto &r : rq) idm |= 1u << (r.id & 15);
            if (__builtin_popcount(idm) >= 2) multi_id_cycles++;
        }
        if (rvalid && t->m_axi_mem_rready) {
            RBurst &rb = rq[cur];
            r_beats++;
            if (++rb.beat == rb.data.size()) { rq.erase(rq.begin() + cur); cur = -1; }
        }
        bool aw_hs = t->m_axi_mem_awvalid && awready, w_hs = t->m_axi_mem_wvalid && wready;
        if (w_hs) {
            size_t done, started; wbursts(done, started);
            bool new_burst = started == done;
            if (new_burst && !aw_hs && awq.size() <= done) w_before_aw++;
        }
        if (aw_hs) {
            int len = t->m_axi_mem_awlen;
            check_ax("AW", t->m_axi_mem_awaddr, len, t->m_axi_mem_awsize, t->m_axi_mem_awburst, t->m_axi_mem_awid,
                     t->m_axi_mem_awcache, t->m_axi_mem_awprot, t->m_axi_mem_awlock);
            size_t done, started; wbursts(done, started);
            if (done > awq.size()) aw_after_wlast++;
            bus_log("mBus AW 0x%08x id %u len %u burst %u", t->m_axi_mem_awaddr, t->m_axi_mem_awid, len, t->m_axi_mem_awburst);
            awq.push_back({t->m_axi_mem_awaddr, len, (int)t->m_axi_mem_awburst, (int)t->m_axi_mem_awid});
            writes++;
        }
        if (w_hs) { wq.push_back({t->m_axi_mem_wdata, (uint8_t)t->m_axi_mem_wstrb, (bool)t->m_axi_mem_wlast}); w_beats++; }
        if (bvalid && t->m_axi_mem_bready) bq.pop_front();
        while (!awq.empty()) {
            size_t n = 0;
            while (n < wq.size() && !wq[n].last) n++;
            if (n == wq.size()) {
                if (wq.size() > (size_t)awq.front().len + 1)
                    violation("mBus W: more beats than AWLEN+1 without WLAST (len %d, beats %zu)", awq.front().len, wq.size());
                break;
            }
            n++;
            WAddr aw = awq.front();
            if ((int)n != aw.len + 1) violation("mBus W: burst of %zu beats for AWLEN+1 = %d", n, aw.len + 1);
            int resp = 0;
            for (size_t i = 0; i < n; i++) {
                uint32_t ba = beat_addr(aw.addr, i, aw.burst, aw.len);
                if (!in_ddr(ba)) { resp = 3; continue; }
                for (int k = 0; k < 4; k++)
                    if (wq[i].strb & (1u << k)) g_ddr.wr8(ba - DDR_BASE + k, (wq[i].data >> (8 * k)) & 0xFF);
            }
            if (resp) { decerr++; TBLOG("mBus DECERR write 0x%08x", aw.addr); }
            bq.push_back({aw.id, resp, lat - 1 + jit_delay(24)});
            wq.erase(wq.begin(), wq.begin() + n);
            awq.pop_front();
        }
    }
    void age() {
        for (auto &r : rq) if (r.delay > 0) r.delay--;
        if (!bq.empty() && bq.front().delay > 0) bq.front().delay--;
    }
    size_t soc_reset() {
        size_t n = rq.size() + awq.size() + wq.size() + bq.size();
        rq.clear(); awq.clear(); wq.clear(); bq.clear();
        cur = -1;
        arready = awready = wready = rvalid = bvalid = false;
        h_ar.pend = h_aw.pend = h_w.pend = false;
        return n;
    }
};

// ---------------------------------------------------------------------------
// UART RX feeder: raw stream or uart_load.py host model
// ---------------------------------------------------------------------------
struct RxFeeder {
    std::vector<uint8_t> data;
    size_t pos = 0;
    bool proto = false, started = false, send_rest = false;
    std::string after;
    uint64_t cycles = 1, next = 0, last_push = 0;
    bool auto_rate = false;               // cycles follow the UART line settings
    uint64_t rate_min = ~0ull, rate_max = 0;
    size_t cur = 0;                       // cursor in g_con
    enum { WAIT_PROMPT, SEND_HDR, WAIT_K, SEND_PAYLOAD, WAIT_DOT, WAIT_RESULT, WAIT_SEGLINE, SEND_REST, DONE } st = WAIT_PROMPT;
    bool cont = false;                    // current frame: entry 0xFFFFFFFF (more frames follow)
    size_t frame_start = 0, frame_end = 0, block_sent = 0;
    int frames = 0, frames_ok = 0, frames_err = 0;
    int oe_frame = -1; size_t oe_byte = 0;
    uint64_t dots = 0;

    bool seen(const char *pat) {
        size_t p = g_con.find(pat, cur);
        if (p == std::string::npos) return false;
        cur = p + strlen(pat);
        return true;
    }
    bool seen_line(const char *pat, std::string &line) {
        size_t p = g_con.find(pat, cur);
        if (p == std::string::npos) return false;
        size_t nl = g_con.find('\n', p);
        if (nl == std::string::npos) return false;
        line = g_con.substr(p, nl - p);
        while (!line.empty() && line.back() == '\r') line.pop_back();
        cur = nl + 1;
        return true;
    }
    bool send_byte() {
        if (cycles == 0 && !auto_rate) { if (g_u16.rxf.size() >= g_u16.depth()) return false; }
        else {
            if (g_cycle < next) return false;
            uint64_t c = auto_rate ? g_u16.line_char() : cycles;
            rate_min = std::min(rate_min, c); rate_max = std::max(rate_max, c);
            next = g_cycle + c;
        }
        g_u16.rx_push(data[pos++]);
        last_push = g_cycle;
        if (proto && frames - 1 == oe_frame && pos == frame_start + 24 + oe_byte + 1) {
            TBLOG("host: line overrun injected after payload byte %zu of frame %d", oe_byte, oe_frame);
            g_u16.oe = true; g_u16.rx_overruns++;
        }
        return true;
    }
    void begin_frame() {
        if (frame_start + 24 > data.size()) { TBLOG("host: truncated frame"); st = DONE; return; }
        const uint8_t *h = &data[frame_start];
        uint32_t size = h[8] | (h[9] << 8) | (h[10] << 16) | ((uint32_t)h[11] << 24);
        uint32_t addr = h[4] | (h[5] << 8) | (h[6] << 16) | ((uint32_t)h[7] << 24);
        uint32_t entry = h[12] | (h[13] << 8) | (h[14] << 16) | ((uint32_t)h[15] << 24);
        cont = entry == 0xFFFFFFFFu;
        frame_end = std::min(data.size(), frame_start + 24 + (size_t)size);
        TBLOG("host: frame %d load=0x%08x size=%u entry=0x%08x%s", frames, addr, size, entry, cont ? " (more follow)" : "");
        cur = g_con.size();
        pos = frame_start; next = std::max(next, g_cycle); st = SEND_HDR; frames++;
    }
    void soc_reset() {
        // a host waiting for a reply after a SoC reset: back to the prompt
        if (proto && st != DONE && st != WAIT_PROMPT) { TBLOG("host: SoC reset during a frame, waiting for the prompt"); st = WAIT_PROMPT; }
        cur = g_con.size();
    }
    void tick() {
        if (data.empty() || st == DONE) return;
        if (!proto) {
            if (!started) {
                if (after.empty() || seen(after.c_str())) { started = true; next = g_cycle; TBLOG("RX start (%zu bytes)", data.size()); }
                else return;
            }
            if (pos < data.size()) send_byte(); else st = DONE;
            return;
        }
        std::string line;
        switch (st) {
        case WAIT_PROMPT:
            if (frame_start >= data.size()) {
                st = DONE;
                TBLOG("host: all %d frames sent (%d OK, %d rejected/CRC ERR)", frames, frames_ok, frames_err);
                return;
            }
            if (!seen(after.c_str())) return;
            if (frames > 0) TBLOG("host: prompt %llu cycles after the last RX byte", (unsigned long long)(g_cycle - last_push));
            begin_frame();
            break;
        case SEND_HDR:
            send_byte();
            if (pos == frame_start + 24) st = WAIT_K;
            break;
        case WAIT_K: {
            size_t k = g_con.find('K', cur), e = g_con.find("E ", cur);
            if (e != std::string::npos && (k == std::string::npos || e < k)) {
                if (seen_line("E ", line)) {
                    TBLOG("host: header rejected: %s", line.c_str());
                    frames_err++; frame_start = frame_end;
                    if (send_rest && pos < frame_end) { TBLOG("host: keeps sending the rest of the frame (%zu bytes)", frame_end - pos); st = SEND_REST; }
                    else st = WAIT_PROMPT;
                }
            } else if (k != std::string::npos) {
                cur = k + 1; TBLOG("host: 'K' received, sending payload"); block_sent = 0; st = SEND_PAYLOAD; uart_stat(true);
            }
            break;
        }
        case SEND_PAYLOAD:
            if (pos >= frame_end) { st = WAIT_RESULT; break; }
            {
                std::string l2;
                if (seen_line("E ", l2)) { TBLOG("host: aborted: %s", l2.c_str()); frames_err++; frame_start = frame_end; st = WAIT_PROMPT; uart_stat(false); break; }
            }
            if (send_byte() && ++block_sent == 65536) { block_sent = 0; st = WAIT_DOT; }
            break;
        case WAIT_DOT: {
            size_t d = g_con.find('.', cur);
            if (d != std::string::npos) { cur = d + 1; dots++; TBLOG("host: '.' received"); st = SEND_PAYLOAD; }
            else if (seen_line("E ", line)) { TBLOG("host: aborted: %s", line.c_str()); frames_err++; frame_start = frame_end; st = WAIT_PROMPT; uart_stat(false); }
            break;
        }
        case WAIT_RESULT:
            if (g_con.size() > cur) uart_stat(false);
            if (seen("OK\r\n")) { TBLOG("host: OK"); frames_ok++; frame_start = frame_end; st = cont ? WAIT_SEGLINE : WAIT_PROMPT; }
            else if (seen("CRC ERR")) { TBLOG("host: CRC ERR"); frames_err++; frame_start = frame_end; st = WAIT_PROMPT; }
            else if (seen_line("E ", line)) { TBLOG("host: aborted: %s", line.c_str()); frames_err++; frame_start = frame_end; st = WAIT_PROMPT; }
            break;
        case WAIT_SEGLINE:
            // non-last frame: like uart_load.py, send the next header as soon
            // as the segment line ("..., more follow") is complete
            if (seen_line("UART: segment ", line)) {
                TBLOG("host: segment line \"%s\"", line.c_str());
                if (frame_start >= data.size()) { TBLOG("host: no further frame in the data"); st = DONE; break; }
                begin_frame();
            } else if (seen_line("E ", line)) { TBLOG("host: aborted: %s", line.c_str()); frames_err++; st = WAIT_PROMPT; }
            break;
        case SEND_REST:
            if (pos >= frame_end) { TBLOG("host: rest of the rejected frame sent"); cur = g_con.size(); st = WAIT_PROMPT; break; }
            send_byte();
            break;
        case DONE: break;
        }
    }
};
static RxFeeder g_rx;

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------
static size_t count_occ(const std::string &s, const std::string &p)
{
    size_t n = 0;
    for (size_t k = s.find(p); k != std::string::npos; k = s.find(p, k + p.size())) n++;
    return n;
}

int main(int argc, char **argv)
{
    g_argc = argc; g_argv = argv;
    Verilated::commandArgs(argc, argv);

    std::string s;
    if (!parg_str("rom", s)) { fprintf(stderr, "usage: %s +rom=<file> [...]\n", argv[0]); return 1; }
    std::vector<uint8_t> rom_img;
    {
        if (s.size() > 4 && s.substr(s.size() - 4) == ".mem") {
            std::ifstream f(s);
            if (!f) { TBLOG("cannot open %s", s.c_str()); return 1; }
            std::string line;
            while (std::getline(f, line)) {
                if (line.empty() || line[0] == '@' || line[0] == '/') continue;
                uint32_t w = strtoul(line.c_str(), nullptr, 16);
                for (int i = 0; i < 4; i++) rom_img.push_back(w >> (8 * i));
            }
        } else {
            rom_img = read_file(s);
        }
        if (rom_img.size() > ROM_SIZE) { TBLOG("ROM image too big (%zu)", rom_img.size()); return 1; }
        std::copy(rom_img.begin(), rom_img.end(), g_rom.begin());
        TBLOG("ROM %s (%zu bytes)", s.c_str(), rom_img.size());
    }

    PBus pbus; MBus mbus;
    if (parg_flag("jitter")) {
        g_jitter = true;
        uint32_t seed = (uint32_t)parg_u64("jitter", 1);
        g_rng.seed(seed ? seed : 1);
        TBLOG("AXI jitter enabled (seed %u)", seed ? seed : 1);
    }
    pbus.lat = (int)parg_u64("io_lat", 2);
    pbus.aw_mode = (int)parg_u64("p_aw_mode", 0);
    mbus.lat = (int)parg_u64("mem_lat", 12);
    mbus.aw_mode = (int)parg_u64("m_aw_mode", 0);
    mbus.w_needs_aw = parg_flag("m_w_needs_aw");
    mbus.r_ooo = parg_flag("m_r_ooo");
    TBLOG("pBus: latency %d, AW mode %d | mBus (SDRAM 64 MiB): latency %d, AW mode %d (%s), W needs AW %d, "
          "read order %s",
          pbus.lat, pbus.aw_mode, mbus.lat, mbus.aw_mode,
          mbus.aw_mode == 0 ? "independent" : mbus.aw_mode == 1 ? "AWREADY after the first W beat" : "AWREADY after WLAST",
          (int)mbus.w_needs_aw, mbus.r_ooo ? "whole bursts of different IDs out of order (+m_r_ooo)" : "in order (PD Avalon slave)");
    g_bus_log = parg_u64("bus_log", 0);
    int ifetch_id = (int)parg_u64("ifetch_id", 0);

    if (parg_str("rx", s)) {
        g_rx.data = read_file(s);
        const std::string rx_name = s;
        g_rx.proto = parg_flag("rx_proto");
        if (!parg_str("rx_after", g_rx.after) && g_rx.proto) g_rx.after = "Waiting for image on UART (h = help)\r\n";
        { std::string t; g_rx.auto_rate = !parg_str("rx_cycles", t); }
        g_rx.cycles = parg_u64("rx_cycles", 1);
        g_rx.send_rest = parg_flag("rx_send_rest");
        if (parg_str("rx_oe_at", s)) { size_t c = s.find(':'); g_rx.oe_frame = atoi(s.substr(0, c).c_str()); g_rx.oe_byte = strtoul(s.substr(c + 1).c_str(), nullptr, 0); }
        if (g_rx.auto_rate) TBLOG("RX %s (%zu bytes, %s, cycles/byte from the UART line settings)",
                                  rx_name.c_str(), g_rx.data.size(), g_rx.proto ? "host protocol" : "raw stream");
        else TBLOG("RX %s (%zu bytes, %s, %llu cycles/byte%s)", rx_name.c_str(), g_rx.data.size(),
                   g_rx.proto ? "host protocol" : "raw stream", (unsigned long long)g_rx.cycles,
                   g_rx.cycles ? "" : " = flow controlled");
    }
    g_u16.tx_cycles = parg_u64("tx_cycles", 0);
    g_rom_text_end = (uint32_t)parg_u64("rom_text_end", 0);
    g_rom_guard = (uint32_t)parg_u64("rom_guard", 0);
    if (g_rom_guard) TBLOG("ROM guard: pBus writes below 0x%08x fail the run", g_rom_guard);
    TBLOG("UART at 0x%08x: altera_16550_uart (regs at +0, stride 4, span 0x%x, FIFO %u, level irq -> irq[1])",
          UART_BASE, UART_SPAN, Uart16550::FIFO_DEPTH);
    g_echo = !parg_flag("quiet");
    if (parg_str("txlog", s)) g_txlog = fopen(s.c_str(), "w");
    g_pio.in = (uint32_t)parg_u64("pio_in", 0x4);
    if (parg_str("sw", s)) g_pio.in = (g_pio.in & ~3u) | ((uint32_t)strtoul(s.c_str(), nullptr, 0) & 3u);
    // mailbox / SDM / flash model
    g_mbx.present = !parg_flag("mbx_off");
    g_mbx.cmd_depth = (unsigned)parg_u64("mbx_cmd_depth", 16);
    g_mbx.rsp_depth = (unsigned)parg_u64("mbx_rsp_depth", 1024);
    g_mbx.max_words = (unsigned)parg_u64("mbx_max_words", 1024);
    g_mbx.cmd_lat = parg_u64("mbx_cmd_lat", 400);
    g_mbx.word_lat = parg_u64("mbx_word_lat", 16);
    g_mbx.err_noopen = (uint32_t)parg_u64("mbx_err_noopen", 0x3FF);
    g_mbx.err_reopen = (uint32_t)parg_u64("mbx_err_reopen", 0x1FF);
    g_mbx.reopen_ok = parg_flag("mbx_reopen_ok");
    g_mbx.need_cs = parg_flag("mbx_need_cs");
    g_mbx.open = parg_flag("mbx_preopen");
    g_mbx.log_left = (unsigned)parg_u64("mbx_log", 64);
    g_mbx.irq_pd = parg_flag("mbx_irq") ? (int)parg_u64("mbx_irq", 2) : -1;
    g_mbx.flash.assign((size_t)parg_u64("flash_size", 16u << 20), 0xFF);
    for (auto &fl : parg_all("flash")) {
        size_t at = fl.rfind('@');
        uint32_t off = at == std::string::npos ? 0 : (uint32_t)strtoul(fl.substr(at + 1).c_str(), nullptr, 0);
        std::string fn = at == std::string::npos ? fl : fl.substr(0, at);
        std::vector<uint8_t> img = read_file(fn);
        if ((uint64_t)off + img.size() > g_mbx.flash.size()) { TBLOG("flash: %s does not fit at 0x%x", fn.c_str(), off); return 1; }
        std::copy(img.begin(), img.end(), g_mbx.flash.begin() + off);
        TBLOG("flash: %s (%zu bytes) -> flash offset 0x%08x", fn.c_str(), img.size(), off);
    }
    for (auto &fo : parg_all("mbx_flip")) g_mbx.flips.push_back((uint32_t)strtoul(fo.c_str(), nullptr, 0));
    for (auto &fs : parg_all("mbx_fault")) {
        // <kind>:<cmd>:<n>[:<code>]
        std::vector<std::string> p; size_t b = 0, e;
        while ((e = fs.find(':', b)) != std::string::npos) { p.push_back(fs.substr(b, e - b)); b = e + 1; }
        p.push_back(fs.substr(b));
        MbxFault f;
        f.kind = p[0];
        f.cmd = p.size() > 1 ? Mailbox::name_idx(p[1]) : -1;
        f.n = p.size() > 2 ? (unsigned)strtoul(p[2].c_str(), nullptr, 0) : 1;
        f.code = p.size() > 3 ? (uint32_t)strtoul(p[3].c_str(), nullptr, 0) : 0x3FF;
        if (f.cmd < 0 || (f.kind != "err" && f.kind != "drop" && f.kind != "hang" && f.kind != "short" && f.kind != "cut")) {
            TBLOG("+mbx_fault=<err|drop|hang|short|cut>:<open|close|set_cs|read|devreg>:<n>[:<code>] expected, got %s", fs.c_str()); return 1;
        }
        g_mbx.faults.push_back(f);
        TBLOG("MBX fault armed: %s on %s #%u%s", f.kind.c_str(), p[1].c_str(), f.n, f.kind == "err" ? (" code " + p[3 < p.size() ? 3 : 0]).c_str() : "");
    }
    if (g_mbx.present)
        TBLOG("MBX at 0x%08x: intel_mailbox_client (cmd FIFO %u, rsp FIFO %u), SDM: %llu cycles/command, %llu cycles/word, "
              "max %u words/READ, flash %zu bytes", MBX_BASE, g_mbx.cmd_depth, g_mbx.rsp_depth,
              (unsigned long long)g_mbx.cmd_lat, (unsigned long long)g_mbx.word_lat, g_mbx.max_words, g_mbx.flash.size());
    else TBLOG("MBX: not present (+mbx_off): 0x%08x decodes to DECERR", MBX_BASE);
    TBLOG("PIO_IN {KEY[1], SW[1:0]} = 0x%x", g_pio.in & 7);
    g_srst_delay = parg_u64("srst_delay", 3);
    g_srst_hold = parg_u64("srst_hold", 65536);
    const bool srst_clear_ddr = parg_flag("srst_clear_ddr");
    const unsigned srst_max = (unsigned)parg_u64("srst_max", 4);

    uint64_t max_cycles = parg_u64("max_cycles", 50000000);
    uint64_t post_cycles = parg_u64("post_cycles", 2000);
    std::vector<std::string> expects = parg_all("expect");
    std::vector<std::string> fail_on = parg_all("fail_on");
    std::vector<std::pair<std::string, size_t>> expect_n;
    for (auto &e : parg_all("expect_n")) {
        size_t c = e.rfind(':');
        if (c == std::string::npos) { TBLOG("+expect_n=<text>:<n> expected"); return 1; }
        expect_n.push_back({e.substr(0, c), strtoul(e.substr(c + 1).c_str(), nullptr, 0)});
    }
    std::vector<std::pair<uint32_t, std::vector<uint8_t>>> chk;
    bool chk_on = false, chk_done = false, chk_fail = false;
    for (auto &cm : parg_all("check_mem")) {
        size_t c = cm.find(':');
        if (c == std::string::npos) { TBLOG("+check_mem=<addr>:<file> expected"); return 1; }
        chk.push_back({(uint32_t)strtoul(cm.substr(0, c).c_str(), nullptr, 0), read_file(cm.substr(c + 1))});
        chk_on = true;
    }
    std::vector<std::pair<uint32_t, std::vector<uint8_t>>> ddr_imgs;
    const bool srst_reload_ddr = parg_flag("srst_reload_ddr");
    for (auto &dl : parg_all("ddr_load")) {
        size_t c = dl.find(':');
        if (c == std::string::npos) { TBLOG("+ddr_load=<addr>:<file> expected"); return 1; }
        uint32_t a = strtoul(dl.substr(0, c).c_str(), nullptr, 0);
        std::vector<uint8_t> img = read_file(dl.substr(c + 1));
        if (!in_ddr(a) || img.size() > DDR_SIZE - (a - DDR_BASE)) { TBLOG("ddr_load: image outside the SDRAM"); return 1; }
        for (size_t k = 0; k < img.size(); k++) g_ddr.wr8(a - DDR_BASE + (uint32_t)k, img[k]);
        TBLOG("ddr_load: %s (%zu bytes) -> 0x%08x (SDRAM model, before reset)", dl.substr(c + 1).c_str(), img.size(), a);
        ddr_imgs.push_back({a, std::move(img)});
    }

    auto top = std::make_unique<Vvexii_axi>();
    std::unique_ptr<VerilatedFstC> tfp;
    uint64_t trace_start = parg_u64("trace_start", 0);
    if (parg_str("trace", s)) {
        Verilated::traceEverOn(true);
        tfp.reset(new VerilatedFstC);
        top->trace(tfp.get(), 99);
        tfp->open(s.c_str());
        TBLOG("FST trace %s from cycle %llu", s.c_str(), (unsigned long long)trace_start);
    }
    uint64_t tstamp = 0;
    auto dump = [&]() { if (tfp && g_cycle >= trace_start) tfp->dump(tstamp); tstamp += 4000; };  // 8 ns period

    top->aclk = 0;
    top->aresetn = 0;
    top->irq = 0;
    pbus.drive(top.get()); mbus.drive(top.get());
    top->eval();

    size_t exp_idx = 0, exp_cursor = 0;
    int64_t pass_at = -1;
    bool fail = false;
    const char *why = "";
    uint64_t first_ifetch = 0;
    bool tx_end_done = false;
    std::string tx_end;
    if (parg_str("tx_end", tx_end)) { std::string t; for (size_t i = 0; i < tx_end.size(); i++) { if (tx_end[i] == '\\' && i + 1 < tx_end.size()) { char c = tx_end[++i]; t.push_back(c == 'n' ? '\n' : c == 'r' ? '\r' : c); } else t.push_back(tx_end[i]); } tx_end = t; }
    auto t0 = std::chrono::steady_clock::now();

    for (g_cycle = 0; ; g_cycle++) {
        if (g_cycle == 10) top->aresetn = 1;
        if (g_srst_start_at && g_cycle >= g_srst_start_at) {
            g_srst_start_at = 0;
            g_soc_resets++;
            top->aresetn = 0;
            g_srst_release_at = g_cycle + (g_srst_hold ? g_srst_hold : 1);
            size_t lost = g_u16.soc_reset();
            size_t pb = pbus.soc_reset(), mb = mbus.soc_reset();
            g_pio.soc_reset();
            if (g_mbx.present) g_mbx.soc_reset();
            g_irq_level = 0;
            g_rx.soc_reset();
            if (srst_clear_ddr) g_ddr.pages.clear();
            if (srst_reload_ddr) {
                for (auto &im : ddr_imgs)
                    for (size_t k = 0; k < im.second.size(); k++) g_ddr.wr8(im.first - DDR_BASE + (uint32_t)k, im.second[k]);
                TBLOG("SoC reset #%u: %zu ddr_load image(s) written into the SDRAM model again (+srst_reload_ddr)",
                      g_soc_resets, ddr_imgs.size());
            }
            // image area: below +rom_guard (_bss_start) if given, else the whole init file
            size_t rom_cmp = g_rom_guard ? std::min<size_t>(g_rom_guard, rom_img.size()) : rom_img.size();
            size_t rom_diff = 0;
            for (size_t k = 0; k < rom_cmp; k++) if (g_rom[k] != rom_img[k]) rom_diff++;
            TBLOG("SoC reset #%u: aresetn=0 for %llu cycles; UART TX characters lost: %zu; dropped pBus/mBus "
                  "transactions: %zu/%zu; PIO, UART reset; SDRAM model %s; on-chip ROM/RAM kept "
                  "(%zu of the %zu image bytes below 0x%zx differ from the init file)",
                  g_soc_resets, (unsigned long long)g_srst_hold, lost, pb, mb,
                  srst_clear_ddr ? "cleared (0xCC)" : "kept", rom_diff, rom_cmp, rom_cmp);
            first_ifetch = 0;
            tx_end_done = false;
            if (g_soc_resets > srst_max) { fail = true; why = "too many SoC resets (+srst_max)"; break; }
        }
        if (g_srst_release_at && g_cycle >= g_srst_release_at) {
            g_srst_release_at = 0;
            top->aresetn = 1;
            TBLOG("SoC reset #%u released: CPU restarts from the reset vector", g_soc_resets);
        }
        // ---- before the rising edge: slave outputs, settle, sample ----
        pbus.drive(top.get());
        mbus.drive(top.get());
        top->irq = (g_u16.irq ? 1u : 0u) | (g_irq_level >> 1)    // port bit 0 = irq[1]
                   | ((g_mbx.irq && g_mbx.irq_pd >= 0) ? 1u << g_mbx.irq_pd : 0u);
        top->eval();
        dump();
        if (top->aresetn) {
            pbus.sample(top.get());
            mbus.sample(top.get(), first_ifetch, ifetch_id);
        }
        // ---- rising edge ----
        top->aclk = 1;
        top->eval();
        dump();
        pbus.age();
        mbus.age();
        g_u16.tick();
        g_mbx.tick();
        g_rx.tick();
        top->aclk = 0;

        if (!tx_end_done && first_ifetch) {
            tx_end_done = true;
            if (g_soc_resets) TBLOG("(boot %u after SoC reset #%u)", g_soc_resets + 1, g_soc_resets);
            bool busy = !g_u16.txf.empty() || g_u16.tx_shift >= 0;
            std::string tail = g_con.substr(g_con.size() > 40 ? g_con.size() - 40 : 0);
            for (auto &c : tail) if (c == '\r' || c == '\n') c = '|';
            TBLOG("first instruction fetch from SDRAM: UART TX %s, console ends with \"%s\"", busy ? "BUSY" : "idle (TEMT)", tail.c_str());
            if (g_mbx.present && g_mbx.n_cmd + g_mbx.cmdf.size())
                TBLOG("MBX at the first instruction fetch from SDRAM: QSPI %s, commands=%llu (CLOSE written %llu), "
                      "response FIFO %zu word(s), command FIFO %zu word(s), SDM %s",
                      g_mbx.open ? "OPEN" : "closed", (unsigned long long)g_mbx.n_cmd, (unsigned long long)g_mbx.n_close_wr,
                      g_mbx.rspf.size(), g_mbx.cmdf.size(), g_mbx.busy ? "busy" : "idle");
            if (!tx_end.empty()) {
                bool ok = !busy && g_con.size() >= tx_end.size() && g_con.compare(g_con.size() - tx_end.size(), tx_end.size(), tx_end) == 0;
                if (!ok) { fail = true; why = "TX not drained before the jump"; }
                else TBLOG("tx_end: last character left the UART before the jump");
            }
        }
        if (chk_on && !chk_done && first_ifetch) {
            chk_done = true;
            size_t nbad = 0;
            for (auto &r : chk) {
                size_t bad = 0, first = (size_t)-1;
                for (size_t k = 0; k < r.second.size(); k++)
                    if (g_ddr.rd8(r.first - DDR_BASE + k) != r.second[k]) { if (first == (size_t)-1) first = k; bad++; }
                if (bad) { nbad++; chk_fail = true; TBLOG("check_mem: MISMATCH %zu bytes in the region @0x%08x, first at 0x%08zx",
                                                        bad, r.first, r.first + first); }
                else TBLOG("check_mem: region @0x%08x + %zu bytes OK", r.first, r.second.size());
            }
            if (!nbad) TBLOG("check_mem: SDRAM model holds the image (all %zu regions) at the first instruction fetch from SDRAM", chk.size());
        }
        while (exp_idx < expects.size()) {
            size_t p = g_con.find(expects[exp_idx], exp_cursor);
            if (p == std::string::npos) break;
            TBLOG("expect[%zu] seen: \"%s\"", exp_idx, expects[exp_idx].c_str());
            exp_cursor = p + expects[exp_idx].size();
            exp_idx++;
            if (exp_idx == expects.size()) pass_at = g_cycle + post_cycles;
        }
        for (auto &f : fail_on)
            if (g_con.find(f) != std::string::npos) { fail = true; why = "fail_on text seen"; TBLOG("fail_on \"%s\" seen", f.c_str()); }
        if (chk_fail) { fail = true; why = "check_mem mismatch"; }
        if (g_rom_guard_viol) { fail = true; why = "write into the ROM image area (+rom_guard)"; }
        if (fail || g_finish) break;
        if (pass_at >= 0 && g_cycle >= (uint64_t)pass_at) break;
        if (g_cycle >= max_cycles) { fail = true; why = "timeout (max_cycles)"; break; }
    }

    double secs = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
    TBLOG("cycles=%llu wall=%.1f s (%.0f kHz)", (unsigned long long)g_cycle, secs, g_cycle / secs / 1e3);
    TBLOG("pBus: reads=%llu writes=%llu (ROM/RAM writes=%llu) W-before-AW=%llu max outstanding R=%zu DECERR=%llu",
          (unsigned long long)pbus.reads, (unsigned long long)pbus.writes, (unsigned long long)g_rom_writes,
          (unsigned long long)pbus.w_before_aw, pbus.max_r, (unsigned long long)g_p_decerr);
    {
        std::string ar_ids, aw_ids;
        for (int i = 0; i < 16; i++) {
            if (mbus.ids_seen & (1ull << i)) ar_ids += " " + std::to_string(i);
            if (mbus.ids_seen & (1ull << (i + 16))) aw_ids += " " + std::to_string(i);
        }
        TBLOG("mBus: AR=%llu AW=%llu R beats=%llu W beats=%llu W-before-AW bursts=%llu AW-after-WLAST=%llu "
              "out-of-order R bursts=%llu max outstanding R=%zu cycles with >=2 read IDs outstanding=%llu DECERR=%llu "
              "ARIDs:%s AWIDs:%s",
              (unsigned long long)mbus.reads, (unsigned long long)mbus.writes, (unsigned long long)mbus.r_beats,
              (unsigned long long)mbus.w_beats, (unsigned long long)mbus.w_before_aw,
              (unsigned long long)mbus.aw_after_wlast, (unsigned long long)mbus.ooo, mbus.max_rq,
              (unsigned long long)mbus.multi_id_cycles, (unsigned long long)mbus.decerr,
              ar_ids.empty() ? " -" : ar_ids.c_str(), aw_ids.empty() ? " -" : aw_ids.c_str());
    }
    TBLOG("UART16550: tx=%zu rx_pops=%llu rx_overruns=%llu tx_drops=%llu irq_rises=%llu IER=0x%02x LCR=0x%02x FCR=0x%02x "
          "divisor=%u divisor programmings with a new value=%llu",
          g_con.size(), (unsigned long long)g_u16.pops, (unsigned long long)g_u16.rx_overruns,
          (unsigned long long)g_u16.tx_drops, (unsigned long long)g_u16.irq_rises, g_u16.ier, g_u16.lcr, g_u16.fcr,
          g_u16.divisor(), (unsigned long long)g_u16.div_changes);
    if (g_u16.tx_chars)
        TBLOG("UART16550 line: TX %llu chars at %llu..%llu cycles/char", (unsigned long long)g_u16.tx_chars,
              (unsigned long long)g_u16.tx_min, (unsigned long long)g_u16.tx_max);
    if (g_rx.pos && g_rx.rate_max)
        TBLOG("UART host RX: %zu bytes sent at %llu..%llu cycles/byte", g_rx.pos,
              (unsigned long long)g_rx.rate_min, (unsigned long long)g_rx.rate_max);
    if (g_rx.proto)
        TBLOG("UART host: frames=%d OK=%d rejected=%d dots=%llu", g_rx.frames, g_rx.frames_ok, g_rx.frames_err,
              (unsigned long long)g_rx.dots);
    if (g_u16.stat_pops > 1)
        TBLOG("UART payload RX: %llu bytes, %.1f cycles/byte avg, max gap %llu cycles, max RX FIFO fill %llu",
              (unsigned long long)g_u16.stat_pops,
              (double)(g_u16.last_pop - g_u16.first_pop) / (g_u16.stat_pops - 1),
              (unsigned long long)g_u16.max_gap, (unsigned long long)g_u16.max_fill);
    if (g_u16.stat_pops > 1) {
        double n = (double)g_u16.stat_pops;
        TBLOG("pBus per payload byte: AR %.2f (UART %.2f, ROM .text fetch %.2f, ROM data %.2f, other %.2f), AW %.2f "
              "[ROM .text end 0x%x]",
              g_win_ar / n, g_win_ar_uart / n, g_win_ar_text / n, g_win_ar_romdata / n, g_win_ar_other / n,
              g_win_aw / n, g_rom_text_end);
    }
    TBLOG("PIO: LED[3:1]=0x%x, out bit 3=%u, PIO_OUT reads=%llu writes=%llu, PIO_IN reads=%llu; SoC resets=%u",
          g_pio.out & 7, (g_pio.out >> 3) & 1, (unsigned long long)g_pio.rd_out, (unsigned long long)g_pio.wr_out,
          (unsigned long long)g_pio.rd_in, g_soc_resets);
    if (g_rom_guard) TBLOG("ROM guard 0x%08x: writes below it=%llu", g_rom_guard, (unsigned long long)g_rom_guard_viol);
    for (auto &e : expect_n) {
        size_t n = count_occ(g_con, e.first);
        TBLOG("expect_n \"%s\": %zu (expected %zu)", e.first.c_str(), n, e.second);
        if (n != e.second && !fail) { fail = true; why = "expect_n count mismatch"; }
    }
    if (g_mbx.present) {
        std::string sq;
        size_t ns = g_mbx.seq.size();
        for (size_t k = 0; k < ns; k++) {
            if (ns > 12 && k == 6) { sq += " ... (" + std::to_string(ns - 12) + " more)"; k = ns - 6; }
            sq += " " + g_mbx.seq[k];
        }
        TBLOG("MBX: CSR accesses=%llu", (unsigned long long)g_mbx.n_acc);
        TBLOG("MBX: commands=%llu OPEN=%llu SET_CS=%llu READ=%llu READ_DEVICE_REG=%llu CLOSE=%llu other=%llu errors=%llu "
              "dropped=%llu bad_len=%llu | OPEN written=%llu CLOSE written=%llu | QSPI %s at the end | READ words=%llu "
              "max words/READ=%llu range=[0x%llx,0x%llx) flipped=%llu | rsp_empty_reads=%llu cmd_with_rsp_pending=%llu "
              "cmd_wr_stalls=%llu max fill cmd/rsp=%llu/%llu | IER=0x%x ISR=0x%x",
              (unsigned long long)g_mbx.n_cmd, (unsigned long long)g_mbx.n_open, (unsigned long long)g_mbx.n_cs,
              (unsigned long long)g_mbx.n_read, (unsigned long long)g_mbx.n_devreg, (unsigned long long)g_mbx.n_close,
              (unsigned long long)g_mbx.n_other, (unsigned long long)g_mbx.n_err, (unsigned long long)g_mbx.n_drop,
              (unsigned long long)g_mbx.n_bad_len, (unsigned long long)g_mbx.n_open_wr, (unsigned long long)g_mbx.n_close_wr,
              g_mbx.open ? "OPEN" : "closed", (unsigned long long)g_mbx.rd_words, (unsigned long long)g_mbx.max_rd_words,
              (unsigned long long)(g_mbx.rd_words ? g_mbx.rd_min : 0), (unsigned long long)g_mbx.rd_max,
              (unsigned long long)g_mbx.n_flipped, (unsigned long long)g_mbx.n_rd_empty,
              (unsigned long long)g_mbx.n_cmd_rsp_pending, (unsigned long long)g_mbx.n_wr_stall,
              (unsigned long long)g_mbx.cmd_max_fill, (unsigned long long)g_mbx.rsp_max_fill, g_mbx.ier, g_mbx.isr());
        TBLOG("MBX sequence:%s", sq.empty() ? " -" : sq.c_str());
        std::string rh;
        for (auto &e : g_mbx.rd_hist) {
            char b[96];
            snprintf(b, sizeof b, " %u:%llu/%llu/%llu", e.first, (unsigned long long)e.second.ok,
                     (unsigned long long)e.second.err, (unsigned long long)e.second.fault);
            rh += b;
        }
        TBLOG("MBX READ sizes (words:ok/err/fault):%s", rh.empty() ? " -" : rh.c_str());
        if (g_mbx.first_cmd_at)
            TBLOG("MBX timing: first command at cycle %llu, OPEN accepted at %llu, CLOSE at %llu",
                  (unsigned long long)g_mbx.first_cmd_at, (unsigned long long)g_mbx.open_at_cycle,
                  (unsigned long long)g_mbx.close_at_cycle);
    }
    TBLOG("AXI protocol violations by the masters: %llu", (unsigned long long)g_axi_viol);
    if (fail) {
        TBLOG("state: pBus r=%zu aw=%zu w=%zu b=%zu | mBus rq=%zu awq=%zu wq=%zu bq=%zu",
              pbus.r.size(), pbus.aw.size(), pbus.w.size(), pbus.b.size(),
              mbus.rq.size(), mbus.awq.size(), mbus.wq.size(), mbus.bq.size());
        TBLOG("state: pBus arvalid=%d awvalid=%d wvalid=%d rready=%d bready=%d araddr=0x%08x awaddr=0x%08x",
              top->m_axi_periph_arvalid, top->m_axi_periph_awvalid, top->m_axi_periph_wvalid,
              top->m_axi_periph_rready, top->m_axi_periph_bready, top->m_axi_periph_araddr, top->m_axi_periph_awaddr);
        TBLOG("state: mBus arvalid=%d awvalid=%d wvalid=%d rready=%d bready=%d araddr=0x%08x awaddr=0x%08x",
              top->m_axi_mem_arvalid, top->m_axi_mem_awvalid, top->m_axi_mem_wvalid,
              top->m_axi_mem_rready, top->m_axi_mem_bready, top->m_axi_mem_araddr, top->m_axi_mem_awaddr);
    }
    if (g_axi_viol && !fail) { fail = true; why = "AXI protocol violation"; }
    if (chk_on && !chk_done && !fail) { fail = true; why = "check_mem: no instruction fetch from SDRAM"; }
    if (g_finish && g_finish_code != 0 && !fail) { fail = true; why = "simctl exit code != 0"; }
    if (!fail && !g_finish && exp_idx < expects.size()) { fail = true; why = "not all expects seen"; }
    if (!fail && !g_finish && expects.empty()) { fail = true; why = "no pass condition"; }
    if (exp_idx < expects.size()) TBLOG("missing expect[%zu]: \"%s\"", exp_idx, expects[exp_idx].c_str());

    if (tfp) tfp->close();
    top->final();
    if (g_txlog) fclose(g_txlog);
    fflush(stdout);
    if (fail) { TBLOG("RESULT: FAIL (%s)", why); return 1; }
    TBLOG("RESULT: PASS");
    return 0;
}
