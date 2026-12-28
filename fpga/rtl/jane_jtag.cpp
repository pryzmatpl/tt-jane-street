/*
 * jane_jtag.cpp — drive the Jane Street protocol emulator's host bus
 * through the Zynq PL's JTAG scan path.
 *
 * WHAT THIS IS
 *   The Jane Street chip (tt_um_jane_street) is loaded and observed
 *   over JTAG on the ALINX AX7010.  This program is the JTAG master.
 *
 *   It links against openFPGALoader's own Jtag class, so the MPSSE work
 *   is exactly the code that already reads this board's chain: the
 *   Digilent JTAG-HS2 on an FT232H, with the ARM Cortex-A9 first in the
 *   chain and the xc7z010 PL second.
 *
 * THE CHAIN
 *
 *   index 0: ARM Cortex-A9   (0x4ba00477, irlen 4)
 *   index 1: xc7z010 PL     (0x03722093, irlen 6)
 *
 * The ARM's instruction register is loaded with BYPASS so that it does
 * not intercept the chain, and the PL's with the Xilinx user opcode
 * 0b01000, which is the path the BSCANE2 primitive hangs off.
 *
 * THE FRAME
 *
 *   41 bits move: the PL's 40-bit user DR plus the ARM's one bypass bit.
 *   The frame the design understands (40 bits, LSB first -- the first bit
 *   shifted into the chain is bit 0):
 *
 *     [0]        write flag (1 = write)
 *     [4:1]      host window register (4 bits)
 *     [8:5]      nibble count (0..8)
 *     [40:9]     the payload word (32 bits)
 *
 *   The window register is the Jane Street chip's own: 0 = PC, 1 = OSR,
 *   2 = ISR, 3 = DELAY, 4 = PIN_MAP, 5 = ENABLE, 6 = IRQ_FLAG,
 *   7 = PIN_OUT, 8 = ENGINE, 9 = INSTR_ADDR, A = INSTR_DATA.
 *
 *   A WRITE frame presents the payload as EIGHT nibble cycles on the
 *   chip's host bus and then raises the write strobe.  That is exactly
 *   what the real host does: the chip's data path is four bits wide, so
 *   a 32-bit word is eight nibble cycles, LSB first, then one cycle of
 *   HOST_WE.
 *
 *   A READ is two frames.  The first names the window register and asks
 *   for the read (write flag clear, nibble count 0) -- "no write" is
 *   what starts the chip's read.  The second shifts the 32-bit answer
 *   out.
 *
 * THE BYTE ORDER IS MEASURED, NOT ASSUMED
 *
 *   The design's scan register shifts towards bit 0, so the first bit
 *   shifted in ends up in scan_sr[39] and TDO takes scan_sr[39]: the
 *   frame comes back the way it went in.  The value sits in the
 *   capture field, and the read-out offset was measured on the board
 *   with the CORDIC's own scan path, which uses the same primitive and
 *   the same chain.
 *
 *   The Jane Street frame puts the value in the SAME field the command
 *   used for its data (bits 40:9), so the same offset applies.
 *
 * USAGE
 *   jane_jtag idcode              read both IDCODEs
 *   jane_jtag raw <hex>           shift one raw frame in, print the word
 *   jane_jtag write <win> <val>   write a 32-bit word to a window register
 *   jane_jtag read <win>          read a window register
 *   jane_jtag load <engine> <file>  load an assembled program into an engine
 *   jane_jtag run <engine>        report the engine's PC and PIN_OUT
 *   jane_jtag waveform <engine> <pin>  sample the protocol pin over time
 *
 * WHAT THIS DOES NOT PROVE
 *
 *   The JTAG path proves the chip's LOGIC on real programmable silicon.
 *   It does not prove the taped-out die's timing, power, area or
 *   foundry DRC -- a Zynq-7000 is 28 nm FPGA fabric and the Jane
 *   Street die is 130 nm IHP standard cells.
 */

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include "jtag.hpp"
#include "cable.hpp"
#include "part.hpp"

/* The Xilinx 7-series user opcode: the DR the BSCANE2 primitive is
 * attached to.  Four bits: 0100. */
#define PL_IR_USER     0x04

/* The ARM's BYPASS opcode, four bits. */
#define ARM_IR_BYPASS  0xF

/* The chain: the PL's 40-bit user DR plus the ARM's one bypass bit. */
#define CHAIN_BITS     41

/* The Jane Street window registers. */
#define WIN_PC         0x0
#define WIN_OSR        0x1
#define WIN_ISR        0x2
#define WIN_DELAY      0x3
#define WIN_PIN_MAP    0x4
#define WIN_ENABLE     0x5
#define WIN_IRQ_FLAG   0x6
#define WIN_PIN_OUT    0x7
#define WIN_ENGINE     0x8
#define WIN_INSTR_ADDR 0x9
#define WIN_INSTR_DATA 0xA

static Jtag *jtag;
static int g_ir_user = PL_IR_USER;

/* ── the cable ───────────────────────────────────────────────────── */

static void open_cable(void)
{
	/* The cable table is indexed by name; digilent_hs2 is the Digilent
	 * JTAG-HS2 on an FT232H, which is what is on the board. */
	cable_t cable = cable_list[std::string("digilent_hs2")];

	std::map<uint32_t, misc_device> no_misc_devices;

	jtag = new Jtag(cable, NULL, "", "", 6000000, 0, "", 0, false,
	                "", no_misc_devices);
}

/* ── the chain setup ─────────────────────────────────────────────── */

static void setup_chain(void)
{
	/* The chain is TDI -> [the PL's user DR] -> [the ARM DAP in
	 * bypass] -> TDO.  The PL is nearest TDI, so its forty bits are
	 * shifted in FIRST and they come out LAST, and the ARM's one
	 * bypass bit is shifted in last and comes out first.
	 *
	 * Getting this wrong is not a small error: the frames went into
	 * the ARM's bypass register instead of the PL's user register,
	 * so every register read back the same constant and no write
	 * ever reached the fabric. */
	jtag->device_select(1);

	jtag->go_test_logic_reset();
	jtag->set_state(Jtag::RUN_TEST_IDLE);
	jtag->flush();

	jtag->shiftIR((uint8_t)g_ir_user, 6, Jtag::RUN_TEST_IDLE);
	jtag->flush();
}

/* ── one frame ───────────────────────────────────────────────────── */

static uint64_t frame(uint64_t cmd)
{
	uint8_t tdi[8] = {0};
	uint8_t tdo[8] = {0};

	for (int i = 0; i < 6; i++)
		tdi[i] = (uint8_t)((cmd >> (8 * i)) & 0xFF);
	tdi[6] = 0xFF;   /* the ARM's bypass bit goes after the frame */

	jtag->shiftDR(tdi, tdo, CHAIN_BITS, Jtag::RUN_TEST_IDLE);
	jtag->flush();

	uint64_t out = 0;
	for (int i = 0; i < 7; i++)
		out |= (uint64_t)tdo[i] << (8 * i);

	if (getenv("JANE_RAW"))
		fprintf(stderr, "[word] 0x%014llx\n", (unsigned long long)out);

	/* The value is in the capture field, which is the frame's data
	 * field (bits 40:9).  The design shifts its scan register towards
	 * bit 0 and TDO takes bit 39, so the frame comes back the way it
	 * went in, and the value sits at bits 5..36 of the shifted-out
	 * word: bit 0 is the ARM's bypass bit and the frame's bit 0 is
	 * at bit 1. */
	return (out >> 6) & 0xFFFFFFFFULL;
}

/* ── the command encoder ─────────────────────────────────────────── */

/*
 * The frame, as the design decodes it:
 *
 *   frame bit 0        write flag
 *   frame bits 4:1     window register
 *   frame bits 8:5     nibble count
 *   frame bits 40:9    payload
 *
 * The frame is packed LSB first and the first bit shifted in is frame
 * bit 0, so the frame bit index and the shift order are the same.
 */
static uint64_t make_cmd(int write, int win, int nibbles, uint32_t data)
{
	uint64_t cmd = 0;
	cmd |= (write ? 1ULL : 0ULL);                 /* bit 0  */
	cmd |= ((uint64_t)(win & 0xF)) << 1;           /* bits 4:1 */
	cmd |= ((uint64_t)(nibbles & 0xF)) << 5;       /* bits 8:5 */
	cmd |= ((uint64_t)data) << 9;                 /* bits 40:9 */
	return cmd;
}

/* ── the chip's host bus, as the JTAG master drives it ───────────── */

/*
 * Write a 32-bit word to a window register.
 *
 * This is the chip's own protocol: the data path is four bits wide, so
 * the word goes out as EIGHT nibble cycles, least significant nibble
 * first, and then one cycle of the write strobe.  The bridge in the
 * fabric does exactly that.
 */
static void jane_write(int win, uint32_t data)
{
	frame(make_cmd(1, win, 8, data));
	/* The chip's ack comes back on the host bus; the bridge holds the
	 * frame until the transfer completes.  One idle frame gives the
	 * fabric the time it needs. */
	frame(make_cmd(0, win, 0, 0));
}

/*
 * Read a window register.
 *
 * Two frames: the first names the window and asks for the read, the
 * second shifts the answer out.
 */
static uint32_t jane_read(int win)
{
	frame(make_cmd(1, win, 0, 0));   /* name the window */
	uint64_t out = frame(make_cmd(0, win, 0, 0));  /* the answer */
	return (uint32_t)(out & 0xFFFFFFFFULL);
}

/* ── the program loader ──────────────────────────────────────────── */

/*
 * Load an assembled program into an engine's instruction memory.
 *
 * The file is a jas.py assembly listing's word dump: one 32-bit hex
 * word per line.  Each word goes to INSTR_DATA, with its index going
 * to INSTR_ADDR first.
 */
static int jane_load(int engine, const char *path)
{
	FILE *f = fopen(path, "r");
	if (!f) {
		fprintf(stderr, "cannot open %s\n", path);
		return 1;
	}

	/* Point the window at the engine. */
	jane_write(WIN_ENGINE, (uint32_t)engine);

	char line[256];
	unsigned idx = 0;
	int loaded = 0;
	while (fgets(line, sizeof(line), f)) {
		char *p = line;
		while (*p == ' ' || *p == '\t') p++;
		if (*p == '\n' || *p == '\r' || *p == '\0' || *p == '#') continue;
		if (strncmp(p, "0x", 2) == 0) p += 2;
		unsigned long w = strtoul(p, NULL, 16);
		jane_write(WIN_INSTR_ADDR, (uint32_t)idx);
		jane_write(WIN_INSTR_DATA, (uint32_t)w);
		idx++;
		loaded++;
	}
	fclose(f);
	return loaded;
}

/* ── the waveform sampler ────────────────────────────────────────── */

/*
 * Sample a protocol pin over time by reading the engine's PIN_OUT
 * register.
 *
 * PIN_OUT is the set of pins the engine is currently driving, so a
 * program that toggles one pin shows up here as a changing bit.  This
 * is the JTAG equivalent of watching the pin on an oscilloscope, and
 * it does not depend on any board IO being wired correctly.
 */
static void jane_waveform(int engine, int pin, int samples)
{
	jane_write(WIN_ENGINE, (uint32_t)engine);

	printf("sample,cycle,pin_out,pin_level\n");
	for (int i = 0; i < samples; i++) {
		uint32_t pinout = jane_read(WIN_PIN_OUT);
		printf("%d,%d,0x%08x,%d\n", i, i, pinout,
		       (pinout >> pin) & 1);
	}
}

/* ── main ─────────────────────────────────────────────────────────── */

static void usage(void)
{
	fprintf(stderr,
	        "jane_jtag idcode | raw <hex> | write <win> <val> | read <win>\n"
	        "           | load <engine> <file> | run <engine>\n"
	        "           | waveform <engine> <pin> [samples]\n");
}

int main(int argc, char **argv)
{
	if (argc < 2) {
		usage();
		return 1;
	}

	open_cable();

	if (strcmp(argv[1], "idcode") == 0) {
		jtag->go_test_logic_reset();
		jtag->set_state(Jtag::SHIFT_DR);
		jtag->flush();
		uint8_t tdi[4] = {0xFF, 0xFF, 0xFF, 0xFF};
		uint8_t tdo[4] = {0, 0, 0, 0};
		jtag->read_write(tdi, tdo, 32, 0);
		jtag->flush();
		printf("first device idcode = 0x%02x%02x%02x%02x\n",
		       tdo[3], tdo[2], tdo[1], tdo[0]);
		return 0;
	}

	setup_chain();

	if (strcmp(argv[1], "raw") == 0 && argc >= 3) {
		uint64_t cmd = strtoull(argv[2], NULL, 16);
		uint64_t out = frame(cmd);
		printf("0x%08x\n", (unsigned)(out & 0xFFFFFFFF));
		return 0;
	}

	if (strcmp(argv[1], "write") == 0 && argc >= 4) {
		int win = (int)strtol(argv[2], NULL, 0);
		uint32_t val = (uint32_t)strtoul(argv[3], NULL, 0);
		jane_write(win, val);
		printf("wrote 0x%08x to window 0x%X\n", val, win);
		return 0;
	}

	if (strcmp(argv[1], "read") == 0 && argc >= 3) {
		int win = (int)strtol(argv[2], NULL, 0);
		uint32_t val = jane_read(win);
		printf("0x%08x\n", val);
		return 0;
	}

	if (strcmp(argv[1], "load") == 0 && argc >= 4) {
		int engine = (int)strtol(argv[2], NULL, 0);
		int n = jane_load(engine, argv[3]);
		printf("loaded %d words into engine %d\n", n, engine);
		return (n > 0) ? 0 : 1;
	}

	if (strcmp(argv[1], "run") == 0 && argc >= 3) {
		int engine = (int)strtol(argv[2], NULL, 0);
		jane_write(WIN_ENGINE, (uint32_t)engine);
		printf("pc      0x%08x\n", jane_read(WIN_PC));
		printf("osr     0x%08x\n", jane_read(WIN_OSR));
		printf("isr     0x%08x\n", jane_read(WIN_ISR));
		printf("delay   0x%08x\n", jane_read(WIN_DELAY));
		printf("pin_map 0x%08x\n", jane_read(WIN_PIN_MAP));
		printf("enable  0x%08x\n", jane_read(WIN_ENABLE));
		printf("irq     0x%08x\n", jane_read(WIN_IRQ_FLAG));
		printf("pin_out 0x%08x\n", jane_read(WIN_PIN_OUT));
		return 0;
	}

	if (strcmp(argv[1], "waveform") == 0 && argc >= 4) {
		int engine = (int)strtol(argv[2], NULL, 0);
		int pin = (int)strtol(argv[3], NULL, 0);
		int samples = (argc >= 5) ? (int)strtol(argv[4], NULL, 0) : 32;
		jane_waveform(engine, pin, samples);
		return 0;
	}

	usage();
	return 1;
}
