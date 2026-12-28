// SPDX-License-Identifier: GPL-2.0-only
/*
 * Lookup of the GTE commands implemented in gte_sh4.S
 */

#include <stddef.h>

#include <libpcsxcore/gte.h>

/* PCSX's own gteGetHandler(), renamed when building gte.c */
gte_handler *gteGetHandler_c(u32 code);

gte_handler gte_sh4_nclip, gte_sh4_avsz3, gte_sh4_avsz4, gte_sh4_mvmva_bugged;

#define DECL_OP(name) \
	gte_handler gte_sh4_##name##_sf0lm0, gte_sh4_##name##_sf0lm1, \
		    gte_sh4_##name##_sf1lm0, gte_sh4_##name##_sf1lm1

DECL_OP(rtps);
DECL_OP(rtpt);
DECL_OP(op);
DECL_OP(sqr);
DECL_OP(gpf);
DECL_OP(gpl);
DECL_OP(dpcs);
DECL_OP(dpct);
DECL_OP(dcpl);
DECL_OP(intpl);
DECL_OP(ncs);
DECL_OP(nct);
DECL_OP(nccs);
DECL_OP(ncct);
DECL_OP(ncds);
DECL_OP(ncdt);
DECL_OP(cc);
DECL_OP(cdp);
DECL_OP(mvmva_v);
DECL_OP(mvmva_ir);
DECL_OP(mvmva_v_notr);
DECL_OP(mvmva_ir_notr);

gte_handler gte_sh4_nct_fpu, gte_sh4_ncct_fpu, gte_sh4_ncds_fpu, gte_sh4_ncdt_fpu;

/* The handlers of one command, indexed by sf * 2 + lm */
#define OP(name) { \
	gte_sh4_##name##_sf0lm0, gte_sh4_##name##_sf0lm1, \
	gte_sh4_##name##_sf1lm0, gte_sh4_##name##_sf1lm1, \
}
/* Those done on the FPU with sf = 1 and lm = 1 */
#define OP_LIGHT(name) { \
	gte_sh4_##name##_sf0lm0, gte_sh4_##name##_sf0lm1, \
	gte_sh4_##name##_sf1lm0, gte_sh4_##name##_fpu, \
}
#define OP1(name) { \
	gte_sh4_##name, gte_sh4_##name, gte_sh4_##name, gte_sh4_##name, \
}

static gte_handler * const gte_sh4_ops[64][4] = {
	[GTEOP_RTPS] = OP(rtps),
	[GTEOP_NCLIP] = OP1(nclip),
	[GTEOP_OP] = OP(op),
	[GTEOP_DPCS] = OP(dpcs),
	[GTEOP_INTPL] = OP(intpl),
	[GTEOP_NCDS] = OP_LIGHT(ncds),
	[GTEOP_CDP] = OP(cdp),
	[GTEOP_NCDT] = OP_LIGHT(ncdt),
	[GTEOP_NCCS] = OP(nccs),
	[GTEOP_CC] = OP(cc),
	[GTEOP_NCS] = OP(ncs),
	[GTEOP_NCT] = OP_LIGHT(nct),
	[GTEOP_SQR] = OP(sqr),
	[GTEOP_DCPL] = OP(dcpl),
	[GTEOP_DPCT] = OP(dpct),
	[GTEOP_AVSZ3] = OP1(avsz3),
	[GTEOP_AVSZ4] = OP1(avsz4),
	[GTEOP_RTPT] = OP(rtpt),
	[GTEOP_GPF] = OP(gpf),
	[GTEOP_GPL] = OP(gpl),
	[GTEOP_NCCT] = OP_LIGHT(ncct),
};

/* Indexed by: no translation * 2 + vector is IR */
static gte_handler * const gte_sh4_mvmva[4][4] = {
	OP(mvmva_v), OP(mvmva_ir), OP(mvmva_v_notr), OP(mvmva_ir_notr),
};

gte_handler *gteGetHandler(u32 code)
{
	unsigned int op = code & 0x3f, sflm, mx, v, cv;
	gte_handler *hdl;

	sflm = ((code >> 18) & 2) | ((code >> 10) & 1);

	if (op == GTEOP_MVMVA) {
		mx = (code >> 17) & 3;
		v = (code >> 15) & 3;
		cv = (code >> 13) & 3;

		if (mx == 3 || cv == 2)
			return gte_sh4_mvmva_bugged;

		return gte_sh4_mvmva[(cv == 3) * 2 + (v == 3)][sflm];
	}

	hdl = gte_sh4_ops[op][sflm];

	return hdl ? hdl : gteGetHandler_c(code);
}
