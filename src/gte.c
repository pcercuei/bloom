// SPDX-License-Identifier: GPL-2.0-only
/*
 * Bloom!
 *
 * Copyright (C) 2026 Paul Cercueil <paul@crapouillou.net>
 */

#include <assert.h>
#include <limits.h>
#include <stdalign.h>
#include <stdint.h>

#include <dc/matrix.h>

#include <libpcsxcore/r3000a.h>
#include <libpcsxcore/gte.h>

#include <lightrec.h>

#include "bloom-config.h"
#include "emu.h"
#include "matrix.h"

extern struct lightrec_ops lightrec_ops;

static inline int32_t gtef_to_int(float f) {
	/* Similar to (s32)floorf(f) without the libc function call.
	 * Will give a rounding error for values that won't fit in int32_t, but
	 * I don't think we care. */
	if (f < 0.0f && (float)(int32_t)f != f)
		f -= 1.0f;

	return (int32_t)f;
}

static inline int32_t sat(int32_t value, int32_t min, int32_t max)
{
	if (value < min)
		value = min;
	else if (value > max)
		value = max;

	return value;
}

static inline int16_t sat_s16(int32_t value)
{
	return sat(value, INT16_MIN, INT16_MAX);
}

static inline uint16_t sat_u16(int32_t value)
{
	return sat(value, 0, UINT16_MAX);
}

static inline int32_t sat_s32(int64_t value)
{
	if (value < INT32_MIN)
		return INT32_MIN;

	if (value > INT32_MAX)
		return INT32_MAX;

	return value;
}

static inline u32 DIVIDE(u16 n, u16 d) {
	return (((u32)n << 16) + (d >> 1)) / d;
}

static inline s32 divide(u16 h, u16 sz3)
{
	if (__builtin_expect(h < sz3 * 2u, 1)) {
		s32 r = DIVIDE(h, sz3);
		return r >= 0x1ffff ? 0x1ffff : r;
	}
	return 0x1ffff;
}

static void bloom_rtps(struct lightrec_registers_cp2 *r, u32 op)
{
	struct psxCP2Regs *regs = (struct psxCP2Regs *)r;
	uint32_t quotient;
	s64 tmp;
	s32 sx, sy;

	bloom_set_curr_matrix(MAT_IS_RMATRIX);

	v4sf_t mat = {
		regs->CP2D.n.v0.x,
		regs->CP2D.n.v0.y,
		regs->CP2D.n.v0.z,
		1.0f,
	};

	v4sf_t result = __builtin_sh_ftrv(mat);

	regs->CP2C.n.flag = 0;

	regs->CP2D.n.mac3 = gtef_to_int(result[2]);
	regs->CP2D.n.mac2 = gtef_to_int(result[1]);
	regs->CP2D.n.mac1 = gtef_to_int(result[0]);

	regs->CP2D.n.sz0 = regs->CP2D.n.sz1;
	regs->CP2D.n.sz1 = regs->CP2D.n.sz2;
	regs->CP2D.n.sz2 = regs->CP2D.n.sz3;

	regs->CP2D.n.ir3 = sat_s16(regs->CP2D.n.mac3);
	regs->CP2D.n.ir2 = sat_s16(regs->CP2D.n.mac2);
	regs->CP2D.n.ir1 = sat_s16(regs->CP2D.n.mac1);

	regs->CP2D.n.sz3.z = sat_u16(regs->CP2D.n.mac3);
	quotient = divide(regs->CP2C.n.h, regs->CP2D.n.sz3.z);
	if (quotient > 0x1ffff)
		quotient = 0x1ffff;

	regs->CP2D.n.sxy0 = regs->CP2D.n.sxy1;
	regs->CP2D.n.sxy1 = regs->CP2D.n.sxy2;

	sx = (s32)(((s64)regs->CP2D.n.ir1 * quotient) >> 16) + (regs->CP2C.n.ofx >> 16);
	regs->CP2D.n.sxy2.x = sat(sx, -0x400, 0x3ff);

	sy = (s32)(((s64)regs->CP2D.n.ir2 * quotient) >> 16) + (regs->CP2C.n.ofy >> 16);
	regs->CP2D.n.sxy2.y = sat(sy, -0x400, 0x3ff);

	tmp = (s64)regs->CP2C.n.dqa * quotient + regs->CP2C.n.dqb;
	regs->CP2D.n.mac0 = sat_s32(tmp);
	regs->CP2D.n.ir0 = sat((s32)(tmp >> 12), 0, 0x1000);
}

static lightrec_gte_handler_t bloom_get_gte_hdl(u32 code, bool nf)
{
	switch (code & 0x3f) {
	case 0x01:
		return bloom_rtps;
	default:
		if (nf)
			return (lightrec_gte_handler_t)gteGetHandler_nf(code);
		else
			return (lightrec_gte_handler_t)gteGetHandler(code);
	}
}

void gte_init(void)
{
	lightrec_ops.cop2_hdl = bloom_get_gte_hdl;
}
