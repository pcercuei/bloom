// SPDX-License-Identifier: GPL-2.0-only
/*
 * The results of Bloom's GTE (src/gte_sh4.S) compared with those of PCSX's
 * (gte.c), then the speed of both, and of C code that uses the FPU (gte_float.c).
 */

#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <arch/timer.h>
#include <libpcsxcore/gte.h>

#include "gte_float.h"

#define NB_RUNS		20000
#define NB_BENCH_INPUTS	16
#define NB_BENCH_LOOPS	400

/* PCSX's own gteGetHandler(), renamed when building gte.c */
gte_handler *gteGetHandler_c(u32 code);

psxRegisters psxRegs;

#define SF	(1 << 19)
#define LM	(1 << 10)

/* How close to PCSX the results have to be */
enum { EXACT, RTP, LIGHT };

static const struct {
	const char *name;
	u8 op, kind;
	bool sflm;
	u32 common;	/* The sf and lm that games use, for the benchmark */
} ops[] = {
	{ "RTPS",  GTEOP_RTPS,  RTP,   true,  SF },
	{ "RTPT",  GTEOP_RTPT,  RTP,   true,  SF },
	{ "NCLIP", GTEOP_NCLIP },
	{ "AVSZ3", GTEOP_AVSZ3 },
	{ "AVSZ4", GTEOP_AVSZ4 },
	{ "MVMVA", GTEOP_MVMVA, EXACT, true,  SF },
	{ "NCS",   GTEOP_NCS,   EXACT, true,  SF | LM },
	{ "NCT",   GTEOP_NCT,   LIGHT, true,  SF | LM },
	{ "NCCS",  GTEOP_NCCS,  EXACT, true,  SF | LM },
	{ "NCCT",  GTEOP_NCCT,  LIGHT, true,  SF | LM },
	{ "NCDS",  GTEOP_NCDS,  LIGHT, true,  SF | LM },
	{ "NCDT",  GTEOP_NCDT,  LIGHT, true,  SF | LM },
	{ "CC",    GTEOP_CC,    EXACT, true,  SF | LM },
	{ "CDP",   GTEOP_CDP,   EXACT, true,  SF | LM },
	{ "DPCS",  GTEOP_DPCS,  EXACT, true,  SF },
	{ "DPCT",  GTEOP_DPCT,  EXACT, true,  SF },
	{ "DCPL",  GTEOP_DCPL,  EXACT, true,  SF },
	{ "INTPL", GTEOP_INTPL, EXACT, true,  SF },
	{ "GPF",   GTEOP_GPF,   EXACT, true,  SF },
	{ "GPL",   GTEOP_GPL,   EXACT, true,  SF },
	{ "SQR",   GTEOP_SQR,   EXACT, true,  SF },
	{ "OP",    GTEOP_OP,    EXACT, true,  SF },
};
#define NB_OPS (sizeof(ops) / sizeof(ops[0]))

static u32 seed = 0x12345678;

static u32 rnd(void)
{
	seed ^= seed << 13;
	seed ^= seed >> 17;
	seed ^= seed << 5;
	return seed;
}

/* Random value in [-max, max] */
static s32 rnds(s32 max)
{
	return (s32)(rnd() % (2u * max + 1)) - max;
}

/* The kind of values that games use */
static void fill_game(psxCP2Regs *r)
{
	unsigned int i, m;

	memset(r, 0, sizeof(*r));

	for (i = 0; i < 3; i++) {
		r->CP2D.p[i * 2].sw.l = rnds(2000);
		r->CP2D.p[i * 2].sw.h = rnds(2000);
		r->CP2D.p[i * 2 + 1].sw.l = rnds(2000);
	}

	r->CP2D.r[6] = rnd();
	r->CP2D.p[8].sw.l = rnd() % 4097;
	for (i = 9; i < 12; i++)
		r->CP2D.p[i].sw.l = rnd() % 4097;
	for (i = 12; i < 15; i++)
		r->CP2D.r[i] = rnd() & 0x00ff00ff;
	for (i = 16; i < 20; i++)
		r->CP2D.p[i].w.l = 1000 + rnd() % 8000;
	for (i = 20; i < 23; i++)
		r->CP2D.r[i] = rnd();

	for (m = 0; m < 2; m++)
		for (i = 0; i < 9; i++)
			(&r->CP2C.p[m * 8].sw.l)[i] = rnds(2300);
	/* The colours of the lights */
	for (i = 0; i < 9; i++)
		(&r->CP2C.p[16].sw.l)[i] = rnd() % 2048;

	r->CP2C.r[5] = rnds(1000);
	r->CP2C.r[6] = rnds(1000);
	r->CP2C.r[7] = 4000 + rnd() % 8000;
	for (i = 13; i < 16; i++)
		r->CP2C.r[i] = rnd() % 1024;
	for (i = 21; i < 24; i++)
		r->CP2C.r[i] = rnd() % 4096;
	r->CP2C.r[24] = 160 << 16;
	r->CP2C.r[25] = 120 << 16;
	r->CP2C.p[26].w.l = 200 + rnd() % 800;
	r->CP2C.p[27].sw.l = -(s32)(rnd() % 4000);
	r->CP2C.r[28] = rnd() % 0x1000000;
	r->CP2C.p[29].sw.l = 0x155;
	r->CP2C.p[30].sw.l = 0x100;
}

/* Strong lights, up to and above what the FPU version of the lighting accepts */
static void fill_bright(psxCP2Regs *r)
{
	unsigned int i, max;

	fill_game(r);

	max = 1u << (6 + rnd() % 8);
	for (i = 0; i < 6; i++)
		if (rnd() & 1)
			r->CP2D.p[i].sw.l = rnds(8000);
	for (i = 9; i < 12; i++)
		r->CP2D.p[i].sw.l = (s32)(rnd() % 6200) - 20;
	r->CP2D.p[8].sw.l = rnd() % 4110;
	for (i = 0; i < 9; i++)
		(&r->CP2C.p[16].sw.l)[i] = rnd() % (max + 1);
	for (i = 13; i < 16; i++)
		r->CP2C.r[i] = rnd() % (max + 1);
	for (i = 21; i < 24; i++)
		r->CP2C.r[i] = rnd() % 0x8100;
}

/* Anything */
static void fill_random(psxCP2Regs *r)
{
	unsigned int i;

	for (i = 0; i < 32; i++) {
		r->CP2D.r[i] = rnd();
		r->CP2C.r[i] = (s32)rnd() >> (rnd() & 31);
	}
}

/* The values around which things overflow */
static void fill_limits(psxCP2Regs *r)
{
	static const u16 v16[] = {
		0, 1, 2, 0xff, 0x100, 0xfff, 0x1000, 0x1001, 0x3ff, 0x400,
		0x7ffe, 0x7fff, 0x8000, 0x8001, 0xf000, 0xfbff, 0xfc00, 0xffff,
	};
	static const u32 v32[] = {
		0, 1, 0xffffffff, 0x7fff, 0x8000, 0xffff8000, 0xffff7fff,
		0x7fffffff, 0x80000000, 0x80000001, 0x7bffffff, 0x7c000000,
		0xfc000000, 0xfbffffff, 0x3ff0000, 0x4000000, 0x7ffff, 0x80000,
	};
	unsigned int i;

	for (i = 0; i < 32; i++) {
		r->CP2D.p[i].w.l = v16[rnd() % (sizeof(v16) / sizeof(v16[0]))];
		r->CP2D.p[i].w.h = v16[rnd() % (sizeof(v16) / sizeof(v16[0]))];
		r->CP2C.p[i].w.l = v16[rnd() % (sizeof(v16) / sizeof(v16[0]))];
		r->CP2C.p[i].w.h = v16[rnd() % (sizeof(v16) / sizeof(v16[0]))];
	}

	/* The 32-bit registers */
	for (i = 0; i < 3; i++) {
		r->CP2C.r[5 + i] = v32[rnd() % (sizeof(v32) / sizeof(v32[0]))];
		r->CP2C.r[13 + i] = v32[rnd() % (sizeof(v32) / sizeof(v32[0]))];
		r->CP2C.r[21 + i] = v32[rnd() % (sizeof(v32) / sizeof(v32[0]))];
	}
	r->CP2C.r[24] = v32[rnd() % (sizeof(v32) / sizeof(v32[0]))];
	r->CP2C.r[25] = v32[rnd() % (sizeof(v32) / sizeof(v32[0]))];
	r->CP2C.r[28] = v32[rnd() % (sizeof(v32) / sizeof(v32[0]))];
}

static const struct {
	const char *name;
	void (*fill)(psxCP2Regs *r);
} inputs[] = {
	{ "game", fill_game },
	{ "bright", fill_bright },
	{ "random", fill_random },
	{ "limits", fill_limits },
};
#define NB_INPUTS (sizeof(inputs) / sizeof(inputs[0]))

/* What a game can read: some registers only have 16 bits */
static u32 read_reg(const psxCP2Regs *r, unsigned int reg)
{
	if (reg >= 32)
		return r->CP2C.r[reg - 32];

	switch (reg) {
	case 1: case 3: case 5: case 8: case 9: case 10: case 11:
		return (s32)r->CP2D.p[reg].sw.l;
	case 7: case 16: case 17: case 18: case 19:
		return r->CP2D.p[reg].w.l;
	case 15:
		return r->CP2D.r[14];
	default:
		return r->CP2D.r[reg];
	}
}

static u32 diff(s32 a, s32 b)
{
	return a > b ? (u32)a - (u32)b : (u32)b - (u32)a;
}

static bool at_limit(const psxCP2Regs *r)
{
	unsigned int i;
	s32 v;

	for (i = 9; i < 12; i++)
		if (r->CP2D.p[i].sw.l == 0x7fff || r->CP2D.p[i].sw.l <= 0)
			return true;
	for (i = 24; i < 28; i++)
		if (r->CP2D.r[i] + 0x8000u >= 0xffff)
			return true;
	for (i = 12; i < 15; i++) {
		v = r->CP2D.p[i].sw.l;
		if (v == -0x400 || v == 0x3ff)
			return true;
		v = r->CP2D.p[i].sw.h;
		if (v == -0x400 || v == 0x3ff)
			return true;
	}

	return false;
}

/* RTPS and RTPT use the FPU: almost everything may be off by one, and MAC0 and IR0 by
 * what one unit of SZ makes. FLAG has to match, unless something is off by one
 * or at a limit. */
static bool close_enough(const psxCP2Regs *in, const psxCP2Regs *a,
			 const psxCP2Regs *b, unsigned int reg)
{
	u32 x = read_reg(a, reg), y = read_reg(b, reg);
	u32 dqa = abs(in->CP2C.p[27].sw.l), sz = a->CP2D.p[19].w.l;
	u32 mac0 = dqa * (0x1ffff / (sz + 1) + 2);
	unsigned int i, h, sxy;

	switch (reg) {
	case 8:
		return diff(x, y) <= (mac0 >> 12) + 1;
	case 12: case 13: case 14: case 15:
		/* Close to the camera, one unit makes up to two pixels, plus the
		 * rounding. If it is SZ that is off by one, the distance to the
		 * center of the projection changes in proportion. */
		i = reg == 15 ? 19 : reg + 5;
		h = in->CP2C.p[26].w.l;
		sz = a->CP2D.p[i].w.l;
		/* Zero or not makes a division overflow or not */
		if (!sz != !b->CP2D.p[i].w.l)
			return true;
		sxy = h >= sz ? 3 : h * 2 >= sz ? 2 : 1;
		if (sz && sz != b->CP2D.p[i].w.l)
			sxy += 1 + 0x8000 * (h < sz * 2 ? h : sz * 2) / sz / sz;
		return diff((s16)x, (s16)y) <= sxy &&
			diff((s32)x >> 16, (s32)y >> 16) <= sxy;
	case 11:
		/* Behind the camera, Z may be rounded towards zero */
		return diff(x, y) <= ((s32)x < 0 ? 2 : 1);
	case 9: case 10:
	case 16: case 17: case 18: case 19:
		return diff(x, y) <= 1;
	case 27:
		if ((s32)x < 0)
			return diff(x, y) <= 2;
		/* fall through */
	case 25: case 26:
		/* Off by up to two if it does not fit in the IR register */
		return diff(x, y) <= (x + 0x8000 > 0xffff ? 2 : 1);
	case 24:
		/* It wraps around when it overflows */
		return x - y <= mac0 || y - x <= mac0;
	case 63:
		if ((x ^ y) & ~0x81c7f000u)
			return false;
		for (i = 8; i < 28; i++)
			if (read_reg(a, i) != read_reg(b, i))
				return true;
		return at_limit(a);
	default:
		return false;
	}
}

/* With the lighting on the FPU, IR1-3 are not rounded down before they are
 * multiplied by the light color matrix: MAC1-3 and IR1-3 may be off by what one
 * unit of each makes. The colors, which are MAC1-3 / 16, may be off by one, and
 * their bits of FLAG may differ if something else does. */
static bool light_close_enough(const psxCP2Regs *in, const psxCP2Regs *a,
			       const psxCP2Regs *b, unsigned int reg)
{
	u32 x = read_reg(a, reg), y = read_reg(b, reg);
	const s16 *lc = &in->CP2C.p[16].sw.l;
	unsigned int i;

	switch (reg) {
	case 9: case 10: case 11:
	case 25: case 26: case 27:
		lc += (reg - 9) % 16 * 3;
		return diff(x, y) <= 2 + (abs(lc[0]) + abs(lc[1]) + abs(lc[2])) / 4096;
	case 20: case 21: case 22:
		for (i = 0; i < 32; i += 8)
			if (diff((x >> i) & 0xff, (y >> i) & 0xff) > 1)
				return false;
		return true;
	case 63:
		if ((x ^ y) & ~0x00380000u)
			return false;
		for (i = 20; i < 28; i++)
			if (read_reg(a, i) != read_reg(b, i))
				return true;
		/* Just below 256, or just above and clamped: 255 either way */
		for (i = 80; i < 92; i++)
			if (((const u8 *)a)[i] == 0xff)
				return true;
		return false;
	default:
		return false;
	}
}

static void print_diff(const char *name, u32 code, const psxCP2Regs *in,
		       const psxCP2Regs *a, const psxCP2Regs *b)
{
	unsigned int i;

	printf("FAIL: %s, opcode 0x%07lx\n", name, (unsigned long)code);

	for (i = 0; i < 64; i++) {
		if (read_reg(a, i) != read_reg(b, i))
			printf("  cp2%c[%u]: was %08lx, expected %08lx, got %08lx\n",
			       i < 32 ? 'd' : 'c', i & 31,
			       (unsigned long)read_reg(in, i),
			       (unsigned long)read_reg(a, i),
			       (unsigned long)read_reg(b, i));
	}
}

/* Returns the number of failures */
static unsigned int test_op(unsigned int o, unsigned int i, unsigned int *close)
{
	unsigned int run, reg, nb_diff, failed = 0;
	static psxCP2Regs in, a, b, c;
	u32 code;

	for (run = 0; run < NB_RUNS; run++) {
		/* All the variants, including those that make no sense */
		code = ops[o].op;
		if (ops[o].op == GTEOP_MVMVA)
			code |= rnd() & 0x0007e000;
		if (ops[o].sflm)
			code |= rnd() & (SF | LM);

		(*inputs[i].fill)(&in);
		a = b = in;

		(*gteGetHandler_c(code))(&a, code);
		(*gteGetHandler(code))(&b, code);

		/* Again, now that the matrix is in XMTRX */
		c = in;
		(*gteGetHandler(code))(&c, code);
		if (memcmp(&b, &c, sizeof(b))) {
			if (!failed++)
				print_diff(ops[o].name, code, &in, &b, &c);
			continue;
		}

		for (reg = 0, nb_diff = 0; reg < 64; reg++) {
			if (read_reg(&a, reg) == read_reg(&b, reg))
				continue;

			nb_diff++;
			if (ops[o].kind == RTP && close_enough(&in, &a, &b, reg))
				continue;
			if (ops[o].kind == LIGHT && light_close_enough(&in, &a, &b, reg))
				continue;
			break;
		}

		if (reg < 64) {
			if (!failed++)
				print_diff(ops[o].name, code, &in, &a, &b);
		} else if (nb_diff) {
			(*close)++;
		}
	}

	return failed;
}

static unsigned int test_results(void)
{
	unsigned int o, i, close, failed, total = 0;

	printf("Results: %u runs per command and kind of input\n", NB_RUNS);

	for (o = 0; o < NB_OPS; o++) {
		printf("%-5s ", ops[o].name);

		for (i = 0; i < NB_INPUTS; i++) {
			close = 0;
			failed = test_op(o, i, &close);
			total += failed;

			printf(" %s: ", inputs[i].name);
			if (failed)
				printf("%u FAILED", failed);
			else if (close)
				printf("ok, %u not exact", close);
			else
				printf("exact");
		}

		printf("\n");
	}

	return total;
}

static void nop_handler(psxCP2Regs *regs, u32 code)
{
}

/* The instruction cache is direct-mapped: a command that lands on the same lines
 * as the loop that calls it looks a lot slower than it is. So have two loops,
 * in different places of the cache, and keep the best time. */
#define DEFINE_CALL_LOOP(name) \
	static __attribute__((noipa, aligned(4096))) \
	void name(gte_handler *hdl, psxCP2Regs *regs, u32 code) \
	{ \
		unsigned int i; \
		\
		for (i = 0; i < NB_BENCH_INPUTS; i++) \
			(*hdl)(&regs[i], code); \
	}

DEFINE_CALL_LOOP(call_loop_a)
DEFINE_CALL_LOOP(call_loop_b)

/* The SH-4 runs at 200 MHz */
static u32 get_cycles(void)
{
	return (u32)(timer_ns_gettime64() / 5);
}

static u32 bench_with(void (*call_loop)(gte_handler *, psxCP2Regs *, u32),
		      gte_handler *hdl, u32 code)
{
	static psxCP2Regs in[NB_BENCH_INPUTS], regs[NB_BENCH_INPUTS];
	unsigned int i, loop;
	u32 start = 0;

	seed = 0x12345678;
	for (i = 0; i < NB_BENCH_INPUTS; i++)
		fill_game(&in[i]);

	/* Games set up the matrices once for many commands */
	for (i = 1; i < NB_BENCH_INPUTS; i++)
		in[i].CP2C = in[0].CP2C;

	/* The first loop is there to fill the caches */
	for (loop = 0; loop <= NB_BENCH_LOOPS; loop++) {
		if (loop == 1)
			start = get_cycles();

		memcpy(regs, in, sizeof(regs));
		(*call_loop)(hdl, regs, code);
	}

	return (get_cycles() - start) / (NB_BENCH_LOOPS * NB_BENCH_INPUTS);
}

static u32 bench(gte_handler *hdl, u32 code)
{
	u32 a = bench_with(call_loop_a, hdl, code);
	u32 b = bench_with(call_loop_b, hdl, code);

	return a < b ? a : b;
}

static void test_speed(void)
{
	u32 empty, c, c_fpu, bloom, code;
	unsigned int o;

	empty = bench(nop_handler, 0);

	printf("\nSpeed: cycles per command, everything in the caches\n");
	printf("%-6s %6s %6s %6s\n", "", "PCSX", "C FPU", "Bloom");

	for (o = 0; o < NB_OPS; o++) {
		code = ops[o].op | ops[o].common;
		c = bench(gteGetHandler_c(code), code) - empty;
		c_fpu = bench(gteGetHandler_float(code), code) - empty;
		bloom = bench(gteGetHandler(code), code) - empty;

		printf("%-6s %6lu %6lu %6lu\n", ops[o].name,
		       (unsigned long)c, (unsigned long)c_fpu,
		       (unsigned long)bloom);
	}
}

int main(int argc, char **argv)
{
	unsigned int failed;

	failed = test_results();
	printf("%s\n", failed ? "FAILED" : "All results are good");

	test_speed();

	return !!failed;
}
