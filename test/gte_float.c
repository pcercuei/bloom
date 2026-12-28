// SPDX-License-Identifier: GPL-2.0-only
/*
 * The GTE commands in plain C, with floats: what the compiler makes of it, to
 * compare the speed of the assembly version with.
 *
 * This is only for the benchmark. It only handles sf = 1, and the results are
 * not exact.
 */

#include <libpcsxcore/gte.h>

#include "gte_float.h"

#define unlikely(x)		__builtin_expect(!!(x), 0)

/* Registers, as unsigned or signed values */
#define DATA(n)			(r->CP2D.r[n])
#define DATA_S(n)		(((s32 *)r->CP2D.r)[n])
#define DATA_S16(n)		(r->CP2D.p[n].sw.l)
#define CTRL_S(n)		(((s32 *)r->CP2C.r)[n])
#define CTRL_S16(n)		(r->CP2C.p[n].sw.l)
#define FLAG			(r->CP2C.r[31])

#define IR0			(DATA_S16(8) * (1.0f / 4096.0f))
#define OP_LM(op)		(((op) >> 10) & 1)

enum light_kind { LIGHT_PLAIN, LIGHT_COLOR, LIGHT_DEPTH };

struct vec {
	float x, y, z;
};

struct matrix {
	struct vec row[3];
};

static __always_inline struct matrix get_matrix(const psxCP2Regs *r, int reg)
{
	const s16 *m = (const s16 *)&r->CP2C.r[reg];
	const float k = 1.0f / 4096.0f;

	return (struct matrix){ {
		{ m[0] * k, m[1] * k, m[2] * k },
		{ m[3] * k, m[4] * k, m[5] * k },
		{ m[6] * k, m[7] * k, m[8] * k },
	} };
}

static __always_inline struct vec get_vertex(const psxCP2Regs *r, int n)
{
	const s16 *v = (const s16 *)&r->CP2D.r[n * 2];

	return (struct vec){ v[0], v[1], v[2] };
}

static __always_inline struct vec get_ir(const psxCP2Regs *r)
{
	return (struct vec){ DATA_S16(9), DATA_S16(10), DATA_S16(11) };
}

static __always_inline struct vec get_mac(const psxCP2Regs *r)
{
	return (struct vec){ DATA_S(25), DATA_S(26), DATA_S(27) };
}

/* TR, BK or FC */
static __always_inline struct vec get_ctrl(const psxCP2Regs *r, int reg)
{
	return (struct vec){ CTRL_S(reg), CTRL_S(reg + 1), CTRL_S(reg + 2) };
}

static __always_inline struct vec get_color(const psxCP2Regs *r, int reg)
{
	const PAIR *p = &r->CP2D.p[reg];

	return (struct vec){ p->b.l, p->b.h, p->b.h2 };
}

static __always_inline struct vec add(struct vec a, struct vec b)
{
	return (struct vec){ a.x + b.x, a.y + b.y, a.z + b.z };
}

static __always_inline struct vec mul(struct vec a, struct vec b)
{
	return (struct vec){ a.x * b.x, a.y * b.y, a.z * b.z };
}

static __always_inline struct vec scale(struct vec v, float k)
{
	return (struct vec){ v.x * k, v.y * k, v.z * k };
}

static __always_inline float dot(struct vec a, struct vec b)
{
	return a.x * b.x + a.y * b.y + a.z * b.z;
}

static __always_inline struct vec transform(const struct matrix *m, struct vec v)
{
	return (struct vec){
		dot(m->row[0], v), dot(m->row[1], v), dot(m->row[2], v),
	};
}

static __always_inline float limit(float val, float min, float max,
				   u32 *flag, u32 bit)
{
	if (unlikely(val > max)) {
		*flag |= bit;
		return max;
	}

	if (unlikely(val < min)) {
		*flag |= bit;
		return min;
	}

	return val;
}

static __always_inline struct vec limit_ir(struct vec v, int lm, u32 *flag)
{
	float min = lm ? 0.0f : -32768.0f;

	return (struct vec){
		limit(v.x, min, 32767.0f, flag, 1 << 24),
		limit(v.y, min, 32767.0f, flag, 1 << 23),
		limit(v.z, min, 32767.0f, flag, 1 << 22),
	};
}

static __always_inline void set_results(psxCP2Regs *r, struct vec mac,
					struct vec ir, u32 flag)
{
	DATA_S(25) = mac.x;
	DATA_S(26) = mac.y;
	DATA_S(27) = mac.z;
	DATA_S(9) = ir.x;
	DATA_S(10) = ir.y;
	DATA_S(11) = ir.z;

	FLAG = (flag & 0x7f87e000) ? flag | 0x80000000 : flag;
}

static __always_inline void push_color(psxCP2Regs *r, struct vec mac, u32 *flag)
{
	u32 red = (s32)limit(mac.x * (1.0f / 16.0f), 0.0f, 255.0f, flag, 1 << 21);
	u32 green = (s32)limit(mac.y * (1.0f / 16.0f), 0.0f, 255.0f, flag, 1 << 20);
	u32 blue = (s32)limit(mac.z * (1.0f / 16.0f), 0.0f, 255.0f, flag, 1 << 19);

	DATA(20) = DATA(21);
	DATA(21) = DATA(22);
	DATA(22) = red | (green << 8) | (blue << 16) | (DATA(6) & 0xff000000);
}

/* RTPS and RTPT */
static __always_inline void project(psxCP2Regs *r, int nb)
{
	const float ofx = CTRL_S(24) * (1.0f / 65536.0f);
	const float ofy = CTRL_S(25) * (1.0f / 65536.0f);
	const float h = r->CP2C.p[26].w.l;
	struct matrix rot = get_matrix(r, 0);
	struct vec tr = get_ctrl(r, 5);
	struct vec v, ir;
	float quotient, sx, sy, mac0;
	u32 flag = 0;
	int i, out;
	s32 z;

	if (nb == 1) {
		DATA(12) = DATA(13);
		DATA(13) = DATA(14);
		DATA(16) = DATA(17);
		DATA(17) = DATA(18);
		DATA(18) = DATA(19);
	} else {
		DATA(16) = DATA(19);
	}

	for (i = 0; i < nb; i++) {
		out = nb == 1 ? 2 : i;

		v = add(transform(&rot, get_vertex(r, i)), tr);
		z = (s32)v.z;
		v.z = z;
		ir = limit_ir(v, 0, &flag);

		if (unlikely((u32)z > 0xffff)) {
			flag |= 1 << 18;
			z = z < 0 ? 0 : 0xffff;
		}
		DATA(17 + out) = z;

		quotient = h / z;
		if (unlikely(!(h < 2 * z))) {
			flag |= 1 << 17;
			quotient = 0x1ffff / 65536.0f;
		}

		ir.x = (s32)ir.x;
		ir.y = (s32)ir.y;
		sx = limit(ir.x * quotient + ofx, -1024.0f, 1023.0f, &flag, 1 << 14);
		sy = limit(ir.y * quotient + ofy, -1024.0f, 1023.0f, &flag, 1 << 13);

		/* Add 1024 to round down */
		DATA(12 + out) = (((s32)(sx + 1024.0f) - 1024) & 0xffff) |
			(((s32)(sy + 1024.0f) - 1024) << 16);
	}

	mac0 = quotient * 65536.0f * CTRL_S16(27) + CTRL_S(28);
	DATA_S(24) = mac0;
	DATA_S(8) = limit(mac0 * (1.0f / 4096.0f), 0.0f, 4096.0f, &flag, 1 << 12);

	set_results(r, v, ir, flag);
}

static void rtps(psxCP2Regs *r, u32 op)
{
	project(r, 1);
}

static void rtpt(psxCP2Regs *r, u32 op)
{
	project(r, 3);
}

static void nclip(psxCP2Regs *r, u32 op)
{
	const PAIR *sxy = &r->CP2D.p[12];
	float x0 = sxy[0].sw.l, y0 = sxy[0].sw.h;
	float x1 = sxy[1].sw.l, y1 = sxy[1].sw.h;
	float x2 = sxy[2].sw.l, y2 = sxy[2].sw.h;

	DATA_S(24) = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0);
	FLAG = 0;
}

static __always_inline void average_z(psxCP2Regs *r, u32 sum, float zsf)
{
	float mac0 = (float)(s32)sum * zsf;
	u32 flag = 0;

	DATA_S(24) = mac0;
	DATA(7) = (s32)limit(mac0 * (1.0f / 4096.0f), 0.0f, 65535.0f, &flag, 1 << 18);
	FLAG = flag ? flag | 0x80000000 : 0;
}

static void avsz3(psxCP2Regs *r, u32 op)
{
	const PAIR *sz = &r->CP2D.p[16];

	average_z(r, sz[1].w.l + sz[2].w.l + sz[3].w.l, CTRL_S16(29));
}

static void avsz4(psxCP2Regs *r, u32 op)
{
	const PAIR *sz = &r->CP2D.p[16];

	average_z(r, sz[0].w.l + sz[1].w.l + sz[2].w.l + sz[3].w.l, CTRL_S16(30));
}

static void mvmva(psxCP2Regs *r, u32 op)
{
	unsigned int mx = (op >> 17) & 3, v = (op >> 15) & 3, cv = (op >> 13) & 3;
	struct matrix m = get_matrix(r, mx * 8);
	struct vec mac;
	u32 flag = 0;

	mac = transform(&m, v < 3 ? get_vertex(r, v) : get_ir(r));
	if (cv < 3)
		mac = add(mac, get_ctrl(r, 5 + cv * 8));

	set_results(r, mac, limit_ir(mac, OP_LM(op), &flag), flag);
}

/* color + (FC - color) * IR0 */
static __always_inline struct vec depth_cue(struct vec color, struct vec fc,
					    float ir0, u32 *flag)
{
	struct vec diff = add(fc, scale(color, -1.0f));

	return add(color, scale(limit_ir(diff, 0, flag), ir0));
}

/* Light nb normals, or start from IR if nb = 0 */
static __always_inline void light(psxCP2Regs *r, int nb, enum light_kind kind,
				  int lm)
{
	struct vec bk = get_ctrl(r, 13), fc, rgb, mac, ir;
	struct matrix light, color = get_matrix(r, 16);
	float ir0 = IR0;
	u32 flag = 0;
	int i;

	if (nb)
		light = get_matrix(r, 8);
	if (kind != LIGHT_PLAIN)
		rgb = scale(get_color(r, 6), 1.0f / 256.0f);
	if (kind == LIGHT_DEPTH)
		fc = get_ctrl(r, 21);

	for (i = 0; i < (nb ? nb : 1); i++) {
		if (nb)
			ir = limit_ir(transform(&light, get_vertex(r, i)), lm, &flag);
		else
			ir = get_ir(r);

		mac = add(transform(&color, ir), bk);
		ir = limit_ir(mac, lm, &flag);

		if (kind != LIGHT_PLAIN) {
			mac = mul(rgb, ir);
			if (kind == LIGHT_DEPTH)
				mac = depth_cue(mac, fc, ir0, &flag);
			ir = limit_ir(mac, lm, &flag);
		}

		push_color(r, mac, &flag);
	}

	set_results(r, mac, ir, flag);
}

#define LIGHT_COMMAND(name, nb, kind) \
static void name(psxCP2Regs *r, u32 op) \
{ \
	if (OP_LM(op)) \
		light(r, nb, kind, 1); \
	else \
		light(r, nb, kind, 0); \
}

LIGHT_COMMAND(ncs, 1, LIGHT_PLAIN)
LIGHT_COMMAND(nct, 3, LIGHT_PLAIN)
LIGHT_COMMAND(nccs, 1, LIGHT_COLOR)
LIGHT_COMMAND(ncct, 3, LIGHT_COLOR)
LIGHT_COMMAND(ncds, 1, LIGHT_DEPTH)
LIGHT_COMMAND(ncdt, 3, LIGHT_DEPTH)
LIGHT_COMMAND(cc, 0, LIGHT_COLOR)
LIGHT_COMMAND(cdp, 0, LIGHT_DEPTH)

static __always_inline void set_color(psxCP2Regs *r, struct vec mac, int lm,
				      u32 flag)
{
	struct vec ir = limit_ir(mac, lm, &flag);

	push_color(r, mac, &flag);
	set_results(r, mac, ir, flag);
}

static void dpcs(psxCP2Regs *r, u32 op)
{
	struct vec color = scale(get_color(r, 6), 16.0f);
	u32 flag = 0;

	color = depth_cue(color, get_ctrl(r, 21), IR0, &flag);
	set_color(r, color, OP_LM(op), flag);
}

static void dpct(psxCP2Regs *r, u32 op)
{
	struct vec color, fc = get_ctrl(r, 21);
	float ir0 = IR0;
	u32 flag = 0;
	int i;

	for (i = 0; i < 3; i++) {
		color = scale(get_color(r, 20), 16.0f);
		color = depth_cue(color, fc, ir0, &flag);
		push_color(r, color, &flag);
	}

	set_results(r, color, limit_ir(color, OP_LM(op), &flag), flag);
}

static void dcpl(psxCP2Regs *r, u32 op)
{
	struct vec color = mul(scale(get_color(r, 6), 1.0f / 256.0f), get_ir(r));
	u32 flag = 0;

	color = depth_cue(color, get_ctrl(r, 21), IR0, &flag);
	set_color(r, color, OP_LM(op), flag);
}

static void intpl(psxCP2Regs *r, u32 op)
{
	struct vec color;
	u32 flag = 0;

	color = depth_cue(get_ir(r), get_ctrl(r, 21), IR0, &flag);
	set_color(r, color, OP_LM(op), flag);
}

static void gpf(psxCP2Regs *r, u32 op)
{
	set_color(r, scale(get_ir(r), IR0), OP_LM(op), 0);
}

static void gpl(psxCP2Regs *r, u32 op)
{
	set_color(r, add(get_mac(r), scale(get_ir(r), IR0)), OP_LM(op), 0);
}

static void sqr(psxCP2Regs *r, u32 op)
{
	struct vec ir = get_ir(r), mac = scale(mul(ir, ir), 1.0f / 4096.0f);
	u32 flag = 0;

	set_results(r, mac, limit_ir(mac, OP_LM(op), &flag), flag);
}

/* The cross product of the diagonal of the rotation matrix and IR */
static void outer_product(psxCP2Regs *r, u32 op)
{
	struct vec ir = get_ir(r), mac, d;
	u32 flag = 0;

	d = (struct vec){ CTRL_S16(0), CTRL_S16(2), CTRL_S16(4) };
	d = scale(d, 1.0f / 4096.0f);

	mac = (struct vec){
		d.y * ir.z - d.z * ir.y,
		d.z * ir.x - d.x * ir.z,
		d.x * ir.y - d.y * ir.x,
	};

	set_results(r, mac, limit_ir(mac, OP_LM(op), &flag), flag);
}

static gte_handler * const handlers[64] = {
	[GTEOP_RTPS] = rtps, [GTEOP_RTPT] = rtpt,
	[GTEOP_NCLIP] = nclip,
	[GTEOP_AVSZ3] = avsz3, [GTEOP_AVSZ4] = avsz4,
	[GTEOP_MVMVA] = mvmva,
	[GTEOP_NCS] = ncs, [GTEOP_NCT] = nct,
	[GTEOP_NCCS] = nccs, [GTEOP_NCCT] = ncct,
	[GTEOP_NCDS] = ncds, [GTEOP_NCDT] = ncdt,
	[GTEOP_CC] = cc, [GTEOP_CDP] = cdp,
	[GTEOP_DPCS] = dpcs, [GTEOP_DPCT] = dpct, [GTEOP_DCPL] = dcpl,
	[GTEOP_INTPL] = intpl,
	[GTEOP_GPF] = gpf, [GTEOP_GPL] = gpl,
	[GTEOP_SQR] = sqr, [GTEOP_OP] = outer_product,
};

gte_handler *gteGetHandler_float(u32 code)
{
	return handlers[code & 0x3f];
}
