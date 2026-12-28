/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * The GTE commands in SH-4 assembly.
 *
 * void handler(psxCP2Regs *regs, u32 op), as returned by gteGetHandler().
 *
 * The matrix products use mac.w, which reads the 16-bit matrix and vector
 * straight from the register file and is exact. The FPU does the perspective
 * division, and all of the usual form of RTPS and RTPT (sf = 1, lm = 0) and of
 * NCT, NCCT, NCDS and NCDT (sf = 1, lm = 1).
 *
 * For RTPS and RTPT, XMTRX holds the rotation matrix and the translation. It has
 * to be left alone by the rest of Bloom, or gte_sh4_invalidate() has to be
 * called.
 *
 * Results and flags are those of PCSX's gte.c, built like Bloom builds it
 * (GTE_MAC123_FLAGLESS, GTE_USE_NATIVE_DIVIDE), except for what is done on the
 * FPU: there the coordinates and the colors may be off by one.
 *
 * FLAG is accumulated in fr0, because it is almost always zero: only the
 * out-of-line fix_* routines, reached when a value has to be clamped, touch it.
 *
 * Expects FPSCR.PR = FPSCR.SZ = 0, and SR.S = 0.
 */

/* Offsets in psxCP2Regs */
#define RGBC		24
#define OTZ		28
#define IR(n)		(32 + 4 * (n))
#define SXY(n)		(48 + 4 * (n))
#define SZ(n)		(64 + 4 * (n))
#define RGB(n)		(80 + 4 * (n))
#define MAC(n)		(96 + 4 * (n))
#define ROT		128
#define TR		148
#define LIGHT		160
#define BK		180
#define COLOR		192
#define FC		212
#define OFX		224
#define H		232
#define DQA		236
#define DQB		240
#define ZSF3		244
#define ZSF4		248
#define FLAG		252

/* The prefix of the C symbols: "_" with the KallistiOS toolchain */
#define PREFIX		__USER_LABEL_PREFIX__

#define KEY		gte_sh4_key

	/* The contents of the first eight control registers when XMTRX was loaded.
	 * No game writes the upper half of R33, so this one never matches. */
	.data
	.balign	32
KEY:
	.long	0, 0, 0, 0, 0x5a5a0000, 0, 0, 0

	.text

.macro FUNC name
	.balign	32
	.global	PREFIX\name
	.type	PREFIX\name, @function
PREFIX\name:
.endm

/* A shift by 12, for the sf = 0 forms */
.macro SHLL12 reg
	shll8	\reg
	shll2	\reg
	shll2	\reg
.endm

/* Store FLAG. Clobbers r0. */
.macro STORE_FLAG
	mov	#(FLAG / 4), r0
	shll2	r0
	fmov.s	fr0, @(r0, r4)
.endm

/* r0 = (one matrix row . vector) >> (12 * sf). Clobbers r1.
 * shr and shl are registers that contain -12 and 20. */
.macro ROW vec, mat, shr, shl, sf, adj=-6
	clrmac
	mac.w	@\vec+, @\mat+
	mac.w	@\vec+, @\mat+
	mac.w	@\vec+, @\mat+
	add	#\adj, \vec
	sts	macl, r0
	.if \sf
	sts	mach, r1
	shld	\shr, r0
	shld	\shl, r1
	or	r1, r0
	.endif
.endm

/* Branch to a stub if r0 does not fit in an IR register. Clobbers r1. */
.macro CHECK_IR stub, lm
	exts.w	r0, r1
	cmp/eq	r1, r0
	bf	\stub
	.if \lm
	cmp/pz	r0
	bf	\stub
	.endif
.endm

/* A stub: call a fix routine, which only modifies r0, r1, T, FPUL and fr0. */
.macro STUB label, fix, back
\label:
	sts.l	pr, @-r15
	bsr	\fix
	 nop
	bra	\back
	 lds.l	@r15+, pr
.endm

.macro IR_STUB n, lm, s
	STUB	1\n, fix_ir\n\()_lm\lm\()_\s, 2\n\()b
.endm

/* OR the constant at label \bits to FLAG */
.macro OR_FLAG bits
	mov.l	r1, @-r15
	mov.l	r2, @-r15
	mov.l	\bits, r1
	flds	fr0, fpul
	sts	fpul, r2
	or	r1, r2
	lds	r2, fpul
	fsts	fpul, fr0
	mov.l	@r15+, r2
	mov.l	@r15+, r1
.endm

/* Clamp r0 to lo or hi depending on its sign. Clobbers r1, for speed: this is
 * not that rare, a face that is turned away from a light ends up here. */
.macro FIX name, lo, hi, bits
	.align	2
\name:
	flds	fr0, fpul
	cmp/pz	r0
	mov.l	8f, r0
	sts	fpul, r1
	or	r1, r0
	lds	r0, fpul
	mov.w	7f, r0
	bf	1f
	mov.w	6f, r0
1:	rts
	 fsts	fpul, fr0
6:	.word	\hi
7:	.word	\lo
	.align	2
8:	.long	\bits
.endm

/* The routines are within the reach of bsr for the code around them */
.macro FIX_ALL s
	FIX	fix_ir1_lm0_\s, -0x8000, 0x7fff, 0x81000000
	FIX	fix_ir2_lm0_\s, -0x8000, 0x7fff, 0x80800000
	FIX	fix_ir3_lm0_\s, -0x8000, 0x7fff, 0x00400000
	FIX	fix_ir1_lm1_\s, 0, 0x7fff, 0x81000000
	FIX	fix_ir2_lm1_\s, 0, 0x7fff, 0x80800000
	FIX	fix_ir3_lm1_\s, 0, 0x7fff, 0x00400000
	FIX	fix_rgb1_\s, 0, 0xff, 0x00200000
	FIX	fix_rgb2_\s, 0, 0xff, 0x00100000
	FIX	fix_rgb3_\s, 0, 0xff, 0x00080000
.endm

/* ---- NCLIP, AVSZ3, AVSZ4 ---- */

/* (SX1 - SX0) * (SY2 - SY0) - (SX2 - SX0) * (SY1 - SY0) */
FUNC gte_sh4_nclip
	add	#SXY(0), r4
	mov.w	@r4+, r0		/* SX0 */
	mov.w	@r4+, r1		/* SY0 */
	mov.w	@r4+, r2		/* SX1 */
	mov.w	@r4+, r3		/* SY1 */
	sub	r0, r2
	mov.w	@r4+, r5		/* SX2 */
	sub	r1, r3
	mov.w	@r4+, r6		/* SY2 */
	sub	r0, r5
	dmuls.l	r5, r3
	sub	r1, r6
	sts	macl, r3
	sts	mach, r5
	dmuls.l	r6, r2
	clrt
	sts	macl, r2
	sts	mach, r1
	subc	r3, r2
	mov	#((FLAG - 60) / 4), r0
	subc	r5, r1
	mov	r2, r7
	shll	r7
	mov.l	r2, @(MAC(0) - 60, r4)
	subc	r7, r7
	shll2	r0
	cmp/eq	r7, r1
	mov	#0, r3
	bf	1f
	rts
	 mov.l	r3, @(r0, r4)
1:	cmp/pz	r1
	mov.l	2f, r3
	bt	3f
	mov.l	4f, r3
3:	rts
	 mov.l	r3, @(r0, r4)
	.align	2
2:	.long	0x80010000
4:	.long	0x80008000

/* void gte_sh4_invalidate(void) */
FUNC gte_sh4_invalidate
	mov.l	1f, r1
	mov.l	2f, r0
	rts
	 mov.l	r0, @(16, r1)
	.align	2
1:	.long	KEY
2:	.long	0x5a5a0000

.macro AVSZ name, zsf, four
FUNC \name
	mov	r4, r1
	add	#64, r1
	mov.l	@(4, r1), r2
	mov.l	@(8, r1), r3
	mov.l	@(12, r1), r5
	extu.w	r2, r2
	extu.w	r3, r3
	mov	#(\zsf / 4), r0
	extu.w	r5, r5
	add	r3, r2
	shll2	r0
	add	r5, r2
	.if \four
	mov.l	@(0, r1), r3
	extu.w	r3, r3
	add	r3, r2
	.endif
	mov.w	@(r0, r4), r0
	mov	#0, r6
	dmuls.l	r0, r2
	mov	#-12, r7
	sts	macl, r0
	sts	mach, r3
	mov.l	r0, @(MAC(0) - 64, r1)
	mov	r0, r2
	shld	r7, r2
	tst	r3, r3
	bf	2f
	extu.w	r2, r5
	cmp/eq	r5, r2
	bf	2f
1:	mov.l	r2, @(OTZ, r4)
	mov	#(FLAG / 4), r0
	shll2	r0
	rts
	 mov.l	r6, @(r0, r4)

	/* Does not fit in OTZ, and maybe not in MAC0 either */
2:	mov.l	10f, r6
	cmp/pz	r3
	mov	#0, r2
	bf	3f
	mov	#-1, r2
	extu.w	r2, r2
3:	mov	r0, r5
	shll	r5
	subc	r5, r5
	cmp/eq	r5, r3
	bt	1b
	cmp/pz	r3
	mov.l	11f, r0
	bt	4f
	shlr	r0
4:	bra	1b
	 or	r0, r6
	.align	2
10:	.long	0x80040000
11:	.long	0x00010000
.endm

	AVSZ	gte_sh4_avsz3, ZSF3, 0
	AVSZ	gte_sh4_avsz4, ZSF4, 1

/* ---- RTPS, RTPT ---- */

/* r0 = (ofs + q * ir) >> 16, plus 0x400. The product is in MACH/MACL.
 * Clobbers r1 and tmp.
 * Normally, ofs is already biased by 0x400 << 16 and is known to be positive.
 * The "wide" form accepts any offset. */
.macro PROJECT ofs, tmp, wide
	sts	macl, r0
	.if \wide
	mov	\ofs, \tmp
	shll	\tmp
	subc	\tmp, \tmp
	.else
	mov	#0, \tmp
	.endif
	sts	mach, r1
	clrt
	addc	\ofs, r0
	addc	\tmp, r1
	xtrct	r1, r0
	.if \wide
	mov	#4, r1
	shll8	r1
	add	r1, r0
	.endif
.endm

/* Transform r7 vertices, the first one going to SXY at offset r6 and to SZ 20
 * bytes further.
 *   r4  the output, advances   r5  the vertices, advances
 *   r6  &R31                  r8  -12   r9  20         r10 vertices left
 *   r11 OFX   r12 OFY         r13 H / 2                 r14 file + 100
 *   fr4 H * 131072            r2  the quotient on exit */
.macro RTP rtps, rtpt, sf, lm, wide=0
	.if \wide == 0
	.if (\sf == 0) || \lm
FUNC \rtps
	mov	r4, r1
	add	#SXY(0), r1
	mov.l	@(SXY(1) - SXY(0), r1), r0
	mov.l	@(SXY(2) - SXY(0), r1), r2
	mov.l	r0, @(0, r1)
	mov.l	@(SZ(1) - SXY(0), r1), r0
	mov.l	r2, @(SXY(1) - SXY(0), r1)
	mov.l	@(SZ(2) - SXY(0), r1), r2
	mov.l	r0, @(SZ(0) - SXY(0), r1)
	mov.l	@(SZ(3) - SXY(0), r1), r3
	mov.l	r2, @(SZ(1) - SXY(0), r1)
	mov	#SXY(2), r6
	mov.l	r3, @(SZ(2) - SXY(0), r1)
	bra	rtp_\sf\lm
	 mov	#1, r7
	.endif
FUNC \rtpt
	mov	r4, r1
	add	#SZ(0), r1
	mov.l	@(SZ(3) - SZ(0), r1), r0
	mov	#3, r7
	mov	#SXY(0), r6
	.if \sf && (\lm == 0)
	bra	rtp_fpu
	.endif
	mov.l	r0, @(0, r1)
rtp_\sf\lm:
	.else
rtp_\sf\lm\()_wide:
	.endif
	mov	#(OFX / 4), r0
	shll2	r0
	mov.l	@(r0, r4), r2
	add	#4, r0
	mov.l	@(r0, r4), r3
	.if \wide == 0
	mov	#4, r1
	shll16	r1
	shll8	r1
	add	r1, r2
	add	r1, r3
	cmp/pz	r2
	bf	90f
	cmp/pz	r3
	bt	91f
90:	mov.l	92f, r0
	jmp	@r0
	 nop
	.align	2
92:	.long	rtp_\sf\lm\()_wide
91:
	.endif
	add	#4, r0
	mov.l	r8, @-r15
	mov.l	r9, @-r15
	mov	#-12, r8
	mov.l	r10, @-r15
	mov	r7, r10
	mov.l	r11, @-r15
	mov	r2, r11
	mov.l	r12, @-r15
	mov	r3, r12
	mov.l	r13, @-r15
	mov	#20, r9
	mov.w	@(r0, r4), r0
	mov.l	r14, @-r15
	mov	r4, r14
	extu.w	r0, r0
	add	#100, r14
	mov	r0, r13
	shll8	r0
	shlr	r13
	shll8	r0
	mov	r4, r5
	shlr	r0
	add	r6, r4
	mov	r14, r6
	add	#(ROT + 12 - 100), r6
	lds	r0, fpul
	fldi0	fr0
	float	fpul, fr4
	fadd	fr4, fr4
	fadd	fr4, fr4

10:	/* Z first, so that the division can run during the X and Y rows */
	clrmac
	mac.w	@r5+, @r6+
	mac.w	@r5+, @r6+
	mac.w	@r5+, @r6+
	mov.l	@(TR + 8 - 100, r14), r2
	add	#-6, r5
	sts	macl, r0
	add	#-18, r6
	sts	mach, r1
	.if \sf == 0
	mov	r2, r3
	SHLL12	r3
	add	r0, r3
	mov.l	r3, @(8, r14)		/* MAC3 */
	.endif
	shld	r8, r0
	shld	r9, r1
	or	r1, r0
	mov.w	71f, r1
	add	r2, r0
	.if \sf
	mov.l	r0, @(8, r14)		/* MAC3 */
	.endif
	cmp/hi	r1, r0
	bt	20f
11:	lds	r0, fpul
	cmp/gt	r13, r0
	fmov	fr4, fr2
	mov.l	r0, @(SZ(1) - 48, r4)
	float	fpul, fr1
	bf	21f
	fdiv	fr1, fr2
12:
	ROW	r5, r6, r8, r9, \sf
	mov.l	@(TR - 100, r14), r1
	.if \sf == 0
	SHLL12	r1
	.endif
	add	r1, r0
	mov.l	r0, @(0, r14)		/* MAC1 */
	CHECK_IR 22f, \lm
13:	mov	r0, r7

	ROW	r5, r6, r8, r9, \sf, 2
	mov.l	@(TR + 4 - 100, r14), r1
	.if \sf == 0
	SHLL12	r1
	.endif
	add	r1, r0
	mov.l	r0, @(4, r14)		/* MAC2 */
	CHECK_IR 23f, \lm
14:	ftrc	fr2, fpul
	sts	fpul, r2
	mov	r0, r3
	add	#1, r2
	shlr	r2			/* q = (H * 0x10000 / SZ) rounded */

	dmuls.l	r2, r7
	PROJECT	r11, r7, \wide
	dmuls.l	r2, r3
	mov.w	72f, r1
	cmp/hi	r1, r0
	bt	24f
15:	mov	r0, r7
	PROJECT	r12, r3, \wide
	mov.w	72f, r1
	cmp/hi	r1, r0
	bt	25f
16:	mov.w	73f, r1
	add	r1, r0
	add	r1, r7
	shll16	r0
	extu.w	r7, r7
	or	r7, r0
	mov.l	r0, @(SXY(0) - 48, r4)
	dt	r10
	bt/s	30f
	 add	#4, r4
	bra	10b
	 nop
71:	.word	0x7fff
72:	.word	0x7ff
73:	.word	-0x400

	STUB	20, fix_sz, 11b
	STUB	21, fix_div, 12b
	STUB	22, fix_ir1_lm\lm\()_rtp, 13b
	STUB	23, fix_ir2_lm\lm\()_rtp, 14b
	STUB	24, fix_sx, 15b
	STUB	25, fix_sy, 16b

30:
	add	#(H - ROT - 12), r6
	mov.w	@(DQA - H, r6), r0
	mov.l	@(DQB - H, r6), r3
	dmuls.l	r2, r0
	mov	r3, r7
	shll	r7
	subc	r7, r7
	sts	macl, r0
	clrt
	sts	mach, r1
	addc	r3, r0
	mov	r0, r2
	addc	r7, r1
	mov.l	r0, @-r14		/* MAC0 */
	shld	r8, r2
	mov.l	@(4, r14), r3		/* MAC1 */
	mov.w	74f, r7
	mov.l	@(8, r14), r5		/* MAC2 */
	mov.l	@(12, r14), r11		/* MAC3 */
	tst	r1, r1
	bf	40f
	cmp/hi	r7, r2
	bt	40f
31:	add	#(IR(0) - MAC(0)), r14
	mov.l	r2, @(0, r14)
	/* The flags of IR1 and IR2 are already set, IR3 has none here */
	exts.w	r3, r0
	cmp/eq	r0, r3
	bf	41f
	.if \lm
	cmp/pz	r3
	bf	41f
	.endif
32:	mov.l	r3, @(4, r14)
	exts.w	r5, r0
	cmp/eq	r0, r5
	bf	42f
	.if \lm
	cmp/pz	r5
	bf	42f
	.endif
33:	mov.l	r5, @(8, r14)
	exts.w	r11, r0
	cmp/eq	r0, r11
	bf	43f
	.if \lm
	cmp/pz	r11
	bf	43f
	.endif
34:	mov.l	r11, @(12, r14)
	add	#(FLAG - H), r6
	fmov.s	fr0, @r6
	mov.l	@r15+, r14
	mov.l	@r15+, r13
	mov.l	@r15+, r12
	mov.l	@r15+, r11
	mov.l	@r15+, r10
	mov.l	@r15+, r9
	rts
	 mov.l	@r15+, r8
74:	.word	0x1000

	/* IR0 out of range, or MAC0 overflow. r1:r0 is the sum. */
40:	mov	r0, r2
	shll	r2
	subc	r2, r2
	cmp/eq	r1, r2
	bt	45f
	cmp/pz	r1
	bf	44f
	OR_FLAG	80f
	bra	45f
	 nop
44:	OR_FLAG	81f
45:	/* The C code truncates the 64-bit value, shifted by 12, to 32 bits */
	shld	r8, r0
	shld	r9, r1
	or	r1, r0
	mov	r0, r2
	cmp/hi	r7, r2
	bf	31b
	OR_FLAG	82f
	cmp/pz	r2
	mov	r7, r2
	bt	46f
	mov	#0, r2
46:	bra	31b
	 nop

.macro SAT label, reg, back
\label:
	mov	#-1, r0
	shlr16	r0
	shlr	r0
	cmp/pz	\reg
	bt	1f
	.if \lm
	mov	#0, r0
	.else
	not	r0, r0
	.endif
1:	bra	\back
	 mov	r0, \reg
.endm
	SAT	41, r3, 32b
	SAT	42, r5, 33b
	SAT	43, r11, 34b
	.purgem	SAT
	.align	2
80:	.long	0x80010000
81:	.long	0x80008000
82:	.long	0x00001000
.endm

/* RTPS and RTPT with sf = 1 and lm = 0, on the FPU.
 *
 * In: r4 file, r6 offset of the first SXY to write.
 *
 * XMTRX is loaded so that X and Y come out with 32768 added. That makes them
 * positive when they fit in IR1 and IR2: then ftrc rounds down like the GTE,
 * and one unsigned comparison checks both limits. SX and SY get 1024 added for
 * the same reasons.
 *
 * Each vertex is loaded and transformed during the division of the one before.
 * Almost always, nothing is out of range. So the limits are only checked at the
 * end, for all of the vertices at once: if one is exceeded, rtp_fpu_ready does
 * the command again, and sets FLAG.
 *
 *   r4  file + 32              r5  the vertices, advances
 *   r3  -1024                  r6  H / 2
 *   r7  all X and Y ORed       r8  all SX and SY       r9  all Z
 *   fr0 the quotient           fr1, fr2 SX, SY         fr3 H
 *   mach the offset of the first SXY */

/* OFX and OFY with 1024 added, -32768, H and H / 2 */
.macro FAST_SETUP ofx, ofy, bias
	mov.l	@r0+, r1
	mov	r4, r5
	mov.l	@r0+, r2
	mov	#0, r7
	mov.l	@r0, r6
	mova	93f, r0
	fmov.s	@r0+, fr0		/* 1 / 65536 */
	lds	r1, fpul
	fmov.s	@r0+, \ofx		/* 1024 */
	float	fpul, fr1
	fmov.s	@r0, \bias		/* -32768 */
	lds	r2, fpul
	extu.w	r6, r6
	float	fpul, fr2
	fmov	\ofx, \ofy
	lds	r6, fpul
	float	fpul, fr3
	mov	#-4, r3
	fmac	fr0, fr1, \ofx
	mov	#0, r9
	fmac	fr0, fr2, \ofy
	shlr	r6
	shll8	r3
	mov	#0, r8
	add	#32, r4
.endm

.macro FAST_LOAD x, y, z, w
	mov.w	@r5+, r0
	mov.w	@r5+, r1
	lds	r0, fpul
	mov.w	@r5+, r0
	float	fpul, \x
	lds	r1, fpul
	fldi1	\w
	float	fpul, \y
	lds	r0, fpul
	add	#2, r5
	float	fpul, \z
.endm

/* The perspective division of vertex \n, while SX and SY of the one before, in
 * fr1 and fr2, are stored (if \prev), and the next one is loaded and transformed
 * (if \next). X, Y and Z are left in \rx, \ry and \rz. */
.macro FAST_POINT x, y, z, n, prev, next, slow, ofx, ofy, bias, rx, ry, rz, nx, ny, nz, nw, nv
	.if \prev
	ftrc	fr1, fpul
	sts	fpul, r0
	ftrc	fr2, fpul
	sts	fpul, r1
	ftrc	\z, fpul
	or	r0, r8
	sts	fpul, \rz
	add	r3, r0
	fmov	fr3, fr0
	mov.w	r0, @(SXY(\n - 2) - 32, r4)
	or	r1, r8
	add	r3, r1
	float	fpul, \z
	mov	r1, r0
	or	\rz, r9
	mov.w	r0, @(SXY(\n - 2) - 32 + 2, r4)
	.else
	ftrc	\z, fpul
	fmov	fr3, fr0
	sts	fpul, \rz
	or	\rz, r9
	float	fpul, \z
	.endif

	cmp/gt	r6, \rz
	mov.l	\rz, @(SZ(\n) - 32, r4)
	bf	\slow
	ftrc	\x, fpul
	fdiv	\z, fr0
	sts	fpul, \rx
	fmov	\ofx, fr1
	fmov	\ofy, fr2
	float	fpul, \x
	or	\rx, r7
	ftrc	\y, fpul
	sts	fpul, \ry
	.if \next
	mov.w	@r5+, r0
	mov.w	@r5+, r1
	.endif
	fadd	\bias, \x
	or	\ry, r7
	float	fpul, \y

	.if \next
	lds	r0, fpul
	mov.w	@r5+, r0
	float	fpul, \nx
	lds	r1, fpul
	fadd	\bias, \y
	float	fpul, \ny
	lds	r0, fpul
	fldi1	\nw
	float	fpul, \nz
	add	#2, r5
	fmac	fr0, \x, fr1
	fmac	fr0, \y, fr2
	ftrv	xmtrx, \nv
	.endif
.endm

	/* After loading another matrix */
rtp_fast:
	mov	#SXY(0), r1
	cmp/eq	r1, r6
	bt	rtpt_fast
	mov.l	r9, @-r15
	FAST_SETUP fr8, fr9, fr10
	FAST_LOAD fr4, fr5, fr6, fr7
	ftrv	xmtrx, fv4
	FAST_POINT fr4, fr5, fr6, 3, 0, 0, 71f, fr8, fr9, fr10, r6, r5, r2
	bra	fast_end
	 fadd	fr10, fr5

71:	bra	72f
	 nop

	.balign	32
rtp_fpu:
	/* Is this the matrix that is in XMTRX? */
	mov.l	92f, r1
	mov	r4, r0
	add	#64, r0
	mov.l	r8, @-r15
	add	#64, r0
	mov.l	@r0+, r5
	mov.l	@r1+, r8
	mov.l	@r0+, r2
	mov.l	@r1+, r3
	xor	r8, r5
	.rept	3
	mov.l	@r0+, r7
	xor	r3, r2
	mov.l	@r1+, r8
	or	r2, r5
	mov.l	@r0+, r2
	xor	r8, r7
	mov.l	@r1+, r3
	or	r7, r5
	.endr
	xor	r3, r2
	lds	r6, mach
	or	r2, r5
	add	#64, r0			/* file + 224: OFX, OFY, H */
	tst	r5, r5
	bt	rtpt_fast
	bra	50f
	 nop

	/* RTPT, Z is out of range */
70:	fmov.s	@r15+, fr14
	fmov.s	@r15+, fr13
	bra	72f
	 fmov.s	@r15+, fr12

rtpt_fast:
	mov.l	r9, @-r15
	fmov.s	fr12, @-r15
	fmov.s	fr13, @-r15
	fmov.s	fr14, @-r15
	FAST_SETUP fr12, fr13, fr14
	FAST_LOAD fr4, fr5, fr6, fr7
	ftrv	xmtrx, fv4
	FAST_POINT fr4, fr5, fr6, 1, 0, 1, 70b, fr12, fr13, fr14, r2, r2, r2, fr8, fr9, fr10, fr11, fv8
	FAST_POINT fr8, fr9, fr10, 2, 1, 1, 70b, fr12, fr13, fr14, r2, r2, r2, fr4, fr5, fr6, fr7, fv4
	FAST_POINT fr4, fr5, fr6, 3, 1, 0, 70f, fr12, fr13, fr14, r6, r5, r2
	fadd	fr14, fr5
	fmov.s	@r15+, fr14
	fmov.s	@r15+, fr13
	fmov.s	@r15+, fr12

	/* The last vertex. fr1 and fr2 are OFX and OFY; r6, r5, r2 X, Y, Z. The
	 * quotient gets one more bit, to round it. */
fast_end:
	mova	94f, r0
	fmov.s	@r0, fr3		/* 131072 */
	fmac	fr0, fr4, fr1
	mov.w	81f, r1			/* -0x8000 */
	fmac	fr0, fr5, fr2
	shll	r9
	fmul	fr3, fr0
	add	r1, r6			/* IR1 */
	ftrc	fr1, fpul
	add	r1, r5			/* IR2 */
	sts	fpul, r0
	or	r9, r7
	ftrc	fr2, fpul
	or	r0, r8
	sts	fpul, r1
	add	r3, r0
	ftrc	fr0, fpul
	or	r1, r8
	mov.w	r0, @(SXY(2) - 32, r4)
	add	r3, r1
	mov.w	82f, r3			/* 0x7ff */
	mov	r1, r0
	shlr16	r7
	mov.w	r0, @(SXY(2) - 32 + 2, r4)
	cmp/hi	r3, r8
	mov	r4, r0
	sts	fpul, r1
	bt	72f
	add	#102, r0
	tst	r7, r7
	add	#102, r0		/* file + DQA */
	bf	72f
	mov.w	@r0+, r8		/* DQA */
	add	#1, r1
	shlr	r1
	add	#2, r0
	extu.w	r1, r3
	cmp/eq	r1, r3
	mov.l	@r0, r3			/* DQB */
	bf	72f			/* The product might not fit in 32 bits */
	mul.l	r1, r8
	mov	r0, r8
	mov.l	r6, @(IR(1) - 32, r4)
	add	#(MAC(3) + 4 - DQB), r0
	mov.l	r5, @(IR(2) - 32, r4)
	sts	macl, r1
	mov.l	r2, @(IR(3) - 32, r4)
	mov.l	r2, @-r0
	addv	r3, r1			/* MAC0 */
	mov.l	r5, @-r0
	mov	r8, r5
	mov.l	r6, @-r0
	mov	#-12, r3
	bt	72f
	mov	r1, r8
	shad	r3, r8			/* IR0 */
	mov.w	83f, r3			/* 0x1000 */
	cmp/hi	r3, r8
	bt	73f
74:	mov.l	r8, @(IR(0) - 32, r4)
	mov.l	r7, @(FLAG - DQB, r5)
	mov.l	r1, @-r0
	mov.l	@r15+, r9
	rts
	 mov.l	@r15+, r8

73:	cmp/pz	r8			/* limH */
	mov	r3, r7
	mov	r3, r8
	bt	74b
	bra	74b
	 mov	#0, r8

70:	fmov.s	@r15+, fr14
	fmov.s	@r15+, fr13
	fmov.s	@r15+, fr12
72:	add	#-32, r4
	mov.l	@r15+, r9
	mov	r4, r0
	sts	mach, r6
	add	#112, r0
	bra	rtp_fpu_ready
	 add	#112, r0

81:	.word	-0x8000
82:	.word	0x7ff
83:	.word	0x1000
	.align	2
92:	.long	KEY
93:	.long	0x37800000		/* 1 / 65536 */
	.long	0x44800000		/* 1024 */
	.long	0xc7000000		/* -32768 */
94:	.long	0x48000000		/* 131072 */

	.purgem	FAST_SETUP
	.purgem	FAST_LOAD
	.purgem	FAST_POINT

/* RTPS alone, when the matrix is in XMTRX. The same as above, but the FIFOs are
 * shifted while the FPU works.
 *
 *   r4  file + 36        r6, r5, r2  X, Y, Z
 *   r3  file + 100, then &DQB */
	/* Another matrix */
48:	mov	r4, r1
	mov.l	r8, @-r15
	add	#SXY(0), r1
	mov.l	@(SXY(1) - SXY(0), r1), r0
	mov.l	@(SXY(2) - SXY(0), r1), r2
	mov.l	r0, @(0, r1)
	mov.l	@(SZ(1) - SXY(0), r1), r0
	mov.l	r2, @(SXY(1) - SXY(0), r1)
	mov.l	@(SZ(2) - SXY(0), r1), r2
	mov.l	r0, @(SZ(0) - SXY(0), r1)
	mov.l	@(SZ(3) - SXY(0), r1), r3
	mov.l	r2, @(SZ(1) - SXY(0), r1)
	mov	#SXY(2), r6
	mov.l	r3, @(SZ(2) - SXY(0), r1)
	mov	r4, r0
	lds	r6, mach
	add	#112, r0
	bra	50f
	 add	#112, r0

	/* Something is out of range */
72:	add	#-36, r4
	mov.l	r8, @-r15
	mov	r4, r0
	mov	#SXY(2), r6
	add	#112, r0
	bra	rtp_fpu_ready
	 add	#112, r0

FUNC gte_sh4_rtps_sf1lm0
	mov.l	92f, r1
	mov	r4, r0
	add	#64, r0
	add	#64, r0
	mov.l	@r0+, r5
	mov.l	@r1+, r6
	mov.l	@r0+, r2
	mov.l	@r1+, r3
	xor	r6, r5
	.rept	3
	mov.l	@r0+, r7
	xor	r3, r2
	mov.l	@r1+, r6
	or	r2, r5
	mov.l	@r0+, r2
	xor	r6, r7
	mov.l	@r1+, r3
	or	r7, r5
	.endr
	add	#64, r0			/* file + 224: OFX, OFY, H */
	xor	r3, r2
	mov.l	@r0+, r1
	or	r2, r5
	mov.l	@r0+, r2
	tst	r5, r5
	mov.l	@r0, r6
	bf	48b

	mova	93f, r0
	lds	r1, fpul
	fmov.s	@r0+, fr0		/* 1 / 65536 */
	mov	r4, r5
	float	fpul, fr1
	fmov.s	@r0+, fr8		/* 1024 */
	extu.w	r6, r6
	lds	r2, fpul
	fmov	fr8, fr9
	fmov.s	@r0, fr10		/* -32768 */
	float	fpul, fr2
	lds	r6, fpul
	fmac	fr0, fr1, fr8
	mov.w	@r5+, r0
	float	fpul, fr3
	mov.w	@r5+, r1
	fmac	fr0, fr2, fr9
	lds	r0, fpul
	add	#36, r4
	mov.w	@r5, r2
	float	fpul, fr4
	lds	r1, fpul
	shlr	r6
	float	fpul, fr5
	lds	r2, fpul
	fldi1	fr7
	mov.l	@(SXY(1) - 36, r4), r0
	float	fpul, fr6
	mov.l	@(SXY(2) - 36, r4), r1
	mov.l	r0, @(SXY(0) - 36, r4)
	mov.l	@(SZ(1) - 36, r4), r0
	ftrv	xmtrx, fv4
	mov.l	r1, @(SXY(1) - 36, r4)
	mov.l	@(SZ(2) - 36, r4), r1
	mov.l	@(SZ(3) - 36, r4), r3
	mov.l	r0, @(SZ(0) - 36, r4)
	mov.l	r1, @(SZ(1) - 36, r4)
	mov.l	r3, @(SZ(2) - 36, r4)
	ftrc	fr6, fpul
	fmov	fr3, fr0
	sts	fpul, r2
	mova	94f, r0
	float	fpul, fr6
	fmov.s	@r0, fr3		/* 131072 */
	cmp/gt	r6, r2
	mov.l	r2, @(SZ(3) - 36, r4)
	bf	72b

	ftrc	fr4, fpul
	fdiv	fr6, fr0
	sts	fpul, r6
	mov	r2, r7
	float	fpul, fr4
	ftrc	fr5, fpul
	shll	r7
	sts	fpul, r5
	or	r6, r7
	fadd	fr10, fr4
	float	fpul, fr5
	mov.w	81f, r1			/* -0x8000 */
	or	r5, r7
	shlr16	r7
	mov	r4, r3
	fadd	fr10, fr5
	tst	r7, r7
	add	#(MAC(1) - 36), r3
	bf	72b
	add	r1, r6
	mov.l	r2, @(IR(3) - 36, r4)
	add	r1, r5
	mov.l	r2, @(8, r3)
	mov.l	r6, @(IR(1) - 36, r4)
	mov.l	r6, @(0, r3)
	mov.l	r5, @(IR(2) - 36, r4)
	mov.l	r5, @(4, r3)
	add	#((DQA - MAC(1)) / 2), r3
	fmac	fr0, fr4, fr8
	add	#((DQA - MAC(1)) / 2), r3
	fmac	fr0, fr5, fr9
	mov	#-4, r5
	fmul	fr3, fr0
	mov.w	@r3+, r2		/* DQA */
	shll8	r5			/* -1024 */
	ftrc	fr8, fpul
	mov.w	82f, r6			/* 0x7ff */
	add	#2, r3
	sts	fpul, r0
	ftrc	fr9, fpul
	mov	r0, r7
	sts	fpul, r1
	add	r5, r0
	ftrc	fr0, fpul
	or	r1, r7
	mov.w	r0, @(SXY(2) - 36, r4)
	add	r5, r1
	mov	r1, r0
	cmp/hi	r6, r7
	mov.w	r0, @(SXY(2) - 36 + 2, r4)
	sts	fpul, r1
	mov	#0, r7
	bt	75f
	mov.l	@r3, r6			/* DQB */
	add	#1, r1
	shlr	r1
	extu.w	r1, r0
	cmp/eq	r1, r0
	bf	75f			/* The product might not fit in 32 bits */
	mul.l	r1, r2
	mov	#-12, r0
	sts	macl, r1
	addv	r6, r1			/* MAC0 */
	bt	75f
	mov	r1, r2
	mov.l	r1, @(MAC(0) - 36, r4)
	shad	r0, r2			/* IR0 */
	mov.w	83f, r0			/* 0x1000 */
	cmp/hi	r0, r2
	bt	73f
74:	mov.l	r7, @(FLAG - DQB, r3)
	rts
	 mov.l	r2, @-r4

73:	cmp/pz	r2			/* limH */
	mov	r0, r7
	mov	r0, r2
	bt	74b
	bra	74b
	 mov	#0, r2

75:	bra	72b
	 nop

81:	.word	-0x8000
82:	.word	0x7ff
83:	.word	0x1000
	.align	2
92:	.long	KEY
93:	.long	0x37800000		/* 1 / 65536 */
	.long	0x44800000		/* 1024 */
	.long	0xc7000000		/* -32768 */
94:	.long	0x48000000		/* 131072 */

/* RTPS and RTPT with sf = 1 and lm = 0, on the FPU, when something is out of
 * range: the limits are checked one by one, to set the bits of FLAG.
 *
 * In: r0 file + 224, r4 file, r6 offset of the first SXY to write, the old r8 on
 * the stack. SXY2 is always the last.
 *
 *   r4  the output, advances   r5  the vertices, advances
 *   r6  H / 2                  r7  FLAG              r8  the end of the output
 *   fr0 the quotient           fr7, fr1, fr2 X, Y, Z before clamping
 *   fr4, fr3 IR1, IR2          fr5, fr6 SX, SY       fr8 H
 *   fr9, fr10 OFX, OFY         fr11 -32768 */
rtp_fpu_ready:
	mov.l	@r0+, r2
	mov	r4, r5
	mov.l	@r0+, r3
	mov	r4, r8
	mov.l	@r0, r7
	mova	91f, r0
	add	#60, r8
	fmov.s	@r0+, fr0		/* 1 / 65536 */
	lds	r2, fpul
	fmov.s	@r0+, fr9		/* 1024 */
	float	fpul, fr1
	fmov.s	@r0+, fr11		/* -32768 */
	lds	r3, fpul
	extu.w	r7, r7
	float	fpul, fr2
	fmov	fr9, fr10
	lds	r7, fpul
	add	r6, r4
	float	fpul, fr8
	mov	r7, r6
	fmac	fr0, fr1, fr9
	shlr	r6
	fmac	fr0, fr2, fr10
	mov	#0, r7

10:	mov.w	@r5+, r0
	mov.w	@r5+, r1
	mov.w	@r5+, r2
	lds	r0, fpul
	add	#2, r5
	float	fpul, fr0
	lds	r1, fpul
	fldi1	fr3
	float	fpul, fr1
	lds	r2, fpul
	mov.w	81f, r0
	float	fpul, fr2
	ftrv	xmtrx, fv0

	ftrc	fr2, fpul
	fmov	fr0, fr7
	sts	fpul, r3
	fmov	fr8, fr0
	float	fpul, fr3
	cmp/hi	r0, r3
	bt	20f
11:	cmp/gt	r6, r3
	mov.l	r3, @(SZ(0) - SXY(0) + 4, r4)
	bf	21f
	fdiv	fr3, fr0
12:	ftrc	fr7, fpul
	sts	fpul, r1
	float	fpul, fr4
	ftrc	fr1, fpul
	sts	fpul, r2
	float	fpul, fr3
	extu.w	r1, r0
	fadd	fr11, fr4
	cmp/eq	r0, r1
	fadd	fr11, fr3
	bf	22f
13:	extu.w	r2, r0
	fmov	fr9, fr5
	cmp/eq	r0, r2
	fmov	fr10, fr6
	bf	23f
14:	fmac	fr0, fr4, fr5
	mov.w	82f, r0
	fmac	fr0, fr3, fr6
	mov.w	83f, r3
	ftrc	fr5, fpul
	sts	fpul, r1
	ftrc	fr6, fpul
	sts	fpul, r2
	cmp/hi	r0, r1
	bt	24f
15:	cmp/hi	r0, r2
	add	r3, r1
	bt	25f
16:	add	r3, r2
	extu.w	r1, r1
	shll16	r2
	or	r1, r2
	mov.l	r2, @r4
	add	#4, r4
	cmp/eq	r4, r8
	bf	10b
	bra	19f
	 mov	r4, r1

	/* These are here to be within the reach of bt and bf */
	/* Z does not fit in IR3, and maybe not in SZ either. ftrc rounded it up
	 * if it is negative. */
20:	cmp/pz	r3
	bt	3f
	add	#-1, r3
3:	exts.w	r3, r0
	cmp/eq	r0, r3
	bt	1f
	mov.l	93f, r0
	or	r0, r7
1:	extu.w	r3, r0
	cmp/eq	r0, r3
	bt	11b
	mov.l	94f, r0
	cmp/pz	r3
	or	r0, r7
	mov	#0, r3
	bf	2f
	mov	#-1, r3
	extu.w	r3, r3
2:	lds	r3, fpul
	bra	11b
	 float	fpul, fr3

	/* Division overflow */
21:	mov.l	95f, r0
	or	r0, r7
	mov.l	96f, r0
	lds	r0, fpul
	bra	12b
	 fsts	fpul, fr0

	/* X or Y do not fit in IR1 and IR2 */
22:	mov.l	97f, r0
	cmp/pz	r1
	or	r0, r7
	mov.l	103f, r0
	fmov	fr11, fr4
	bf	13b
	lds	r0, fpul
	bra	13b
	 fsts	fpul, fr4
23:	mov.l	98f, r0
	cmp/pz	r2
	or	r0, r7
	mov.l	103f, r0
	fmov	fr11, fr3
	bf	14b
	lds	r0, fpul
	bra	14b
	 fsts	fpul, fr3

	/* SX and SY out of range, and maybe MAC0 as well.
	 * r0 and r3 are 0x7ff and -0x400. */
.macro CLAMP_SXY label, bits, reg, back
\label:	mov.l	\bits, r0
	add	r3, \reg
	or	r0, r7
	exts.w	\reg, r0
	cmp/eq	r0, \reg
	bt	3f
	cmp/pz	\reg
	mov.l	101f, r0
	bt	2f
	mov.l	102f, r0
2:	or	r0, r7
3:	cmp/pz	\reg
	mov.w	85f, r0
	mov	r0, \reg
	bt	4f
	mov	#0, \reg
4:	bra	\back
	 nop
.endm
	CLAMP_SXY 24, 99f, r1, 15b
	CLAMP_SXY 25, 100f, r2, 26f
	.purgem	CLAMP_SXY
26:	bra	16b
	 nop

	/* The IR and MAC registers of the last vertex, and the depth cueing.
	 * r4 is file + 60. The quotient gets one more bit, to round it. */
19:	mova	92f, r0
	fmov.s	@r0, fr5
	add	#88, r1
	ftrc	fr4, fpul
	fmul	fr5, fr0
	sts	fpul, r5
	add	#(DQA - 60 - 88), r1
	ftrc	fr3, fpul
	mov.l	r5, @(MAC(1) - 60, r4)
	sts	fpul, r6
	mov.l	@(DQB - DQA, r1), r3
	ftrc	fr2, fpul
	mov.l	r6, @(MAC(2) - 60, r4)
	sts	fpul, r8
	tst	r7, r7
	ftrc	fr0, fpul
	mov.l	r8, @(MAC(3) - 60, r4)
	sts	fpul, r2
	bf	60f
30:	mov.w	@r1, r0
	add	#1, r2
	shlr	r2
	dmuls.l	r2, r0
	mov	r3, r2
	shll	r2
	subc	r2, r2
	sts	macl, r0
	clrt
	sts	mach, r1
	addc	r3, r0
	addc	r2, r1
	mov	r0, r2
	mov	#-12, r3
	shad	r3, r2
	mov.w	84f, r3
	tst	r1, r1
	mov.l	r0, @(MAC(0) - 60, r4)
	bf	40f
	cmp/hi	r3, r2
	bt	40f
31:	add	#(IR(0) - 60), r4
	mov	#((FLAG - IR(0)) / 4), r0
	mov.l	r2, @(0, r4)
	shll2	r0
	mov.l	r5, @(4, r4)
	mov.l	r6, @(8, r4)
	mov.l	r8, @(12, r4)
	mov.l	r7, @(r0, r4)
	rts
	 mov.l	@r15+, r8

81:	.word	0x7fff
82:	.word	0x7ff
83:	.word	-0x400
84:	.word	0x1000
	.align	2
91:	.long	0x37800000		/* 1 / 65536 */
	.long	0x44800000		/* 1024 */
	.long	0xc7000000		/* -32768 */
92:	.long	0x48000000		/* 131072 */

	/* IR0 out of range, or MAC0 overflow. r1:r0 is the sum, r3 0x1000. */
40:	mov	r0, r2
	shll	r2
	subc	r2, r2
	cmp/eq	r1, r2
	bt	45f
	cmp/pz	r1
	mov.l	101f, r2
	bt	44f
	mov.l	102f, r2
44:	or	r2, r7
45:	/* The C code truncates the 64-bit value, shifted by 12, to 32 bits */
	mov	r0, r2
	mov	#-12, r0
	shld	r0, r2
	mov	#20, r0
	shld	r0, r1
	or	r1, r2
	cmp/hi	r3, r2
	bf	46f
	or	r3, r7
	cmp/pz	r2
	mov	r3, r2
	bt	46f
	mov	#0, r2
46:	bra	31b
	 nop

	/* Something was clamped: MAC1-3 might not be the same as IR1-3 */
60:	ftrc	fr7, fpul
	sts	fpul, r0
	cmp/pz	r0
	bt	61f
	add	#-1, r0
61:	mov.w	86f, r8
	add	r8, r0
	mov.l	r0, @(MAC(1) - 60, r4)
	ftrc	fr1, fpul
	sts	fpul, r0
	cmp/pz	r0
	bt	62f
	add	#-1, r0
62:	add	r8, r0
	mov.l	r0, @(MAC(2) - 60, r4)
	ftrc	fr2, fpul
	sts	fpul, r0
	cmp/pz	r0
	bt	63f
	add	#-1, r0
63:	mov.l	r0, @(MAC(3) - 60, r4)
	cmp/ge	r8, r0
	bf	65f			/* IR3 = -0x8000 */
	not	r8, r8
	cmp/gt	r8, r0
	bt	65f			/* IR3 = 0x7fff */
	mov	r0, r8
65:	bra	30b
	 nop
85:	.word	0x7ff
86:	.word	-0x8000

	.align	2
93:	.long	0x00400000
94:	.long	0x80040000
95:	.long	0x80020000
96:	.long	0x3fffff80		/* 0x1ffff / 65536 */
97:	.long	0x81000000
98:	.long	0x80800000
99:	.long	0x80004000
100:	.long	0x80002000
101:	.long	0x80010000
102:	.long	0x80008000
103:	.long	0x46fffe00		/* 32767 */

	/* Load XMTRX. If the translation does not fit in 20 bits, a float would not
	 * be precise enough: leave the command to the integer version. */
50:	add	#-96, r0		/* the matrix */
	mov	#1, r3
	mov	#20, r5
	mov.l	@(20, r0), r1
	shld	r5, r3
	mov.l	@(24, r0), r2
	mov	r3, r7
	mov.l	@(28, r0), r5
	shlr	r7
	add	r7, r1
	add	r7, r2
	cmp/hs	r3, r1
	bt	51f
	cmp/hs	r3, r2
	add	r7, r5
	bt	51f
	cmp/hs	r3, r5
	bt	51f

	mov.l	103f, r1
	.irp	n, 0, 4, 8, 12, 16, 20, 24, 28
	mov.l	@(\n, r0), r2
	mov.l	r2, @(\n, r1)
	.endr

	mov.l	104f, r2
	mov.l	105f, r3
	frchg
	lds	r2, fpul
	fsts	fpul, fr3		/* 1 / 4096 */
	lds	r3, fpul
	fsts	fpul, fr7		/* 1 / 128 */
	/* In the order of the GTE's registers, which is by rows */
	.irp	reg, fr0, fr4, fr8, fr1, fr5, fr9, fr2, fr6, fr10
	mov.w	@r0+, r2
	lds	r2, fpul
	float	fpul, \reg
	fmul	fr3, \reg
	.endr
	add	#2, r0
	mov	#1, r3
	mov.l	@r0+, r1		/* TRX */
	shll8	r3
	mov.l	@r0+, r2		/* TRY */
	shll8	r3
	shlr	r3
	mov.l	@r0+, r5		/* TRZ */
	add	r3, r1
	add	r3, r2
	lds	r1, fpul
	float	fpul, fr12
	lds	r2, fpul
	float	fpul, fr13
	lds	r5, fpul
	float	fpul, fr14
	/* The product is not exact, and rounding down would turn 4.9999 into 4.
	 * The matrix has 12 fractional bits, this only matters to the last 5. */
	fadd	fr7, fr12
	fadd	fr7, fr13
	fadd	fr7, fr14
	fldi0	fr3
	fldi0	fr7
	fldi0	fr11
	fldi0	fr15
	frchg
	bra	rtp_fast
	 add	#64, r0

51:	mov.l	106f, r0
	mov	#(SXY(0)), r1
	mov	#3, r7
	cmp/eq	r1, r6
	bt	52f
	mov	#1, r7
52:	jmp	@r0
	 mov.l	@r15+, r8
	.align	2
103:	.long	KEY
104:	.long	0x39800000
105:	.long	0x3c000000
106:	.long	rtp_10

	RTP	gte_sh4_rtps_sf1lm0, gte_sh4_rtpt_sf1lm0, 1, 0
	RTP	gte_sh4_rtps_sf1lm1, gte_sh4_rtpt_sf1lm1, 1, 1
	RTP	gte_sh4_rtps_sf0lm0, gte_sh4_rtpt_sf0lm0, 0, 0
	RTP	gte_sh4_rtps_sf0lm1, gte_sh4_rtpt_sf0lm1, 0, 1

/* r0 = SZ before clamping, outside of 0..0x7fff: limB3 and limD */
	.align	2
fix_sz:
	mov.l	r3, @-r15
	exts.w	r0, r3
	cmp/eq	r0, r3
	bt	1f
	OR_FLAG	8f
1:	extu.w	r0, r3
	cmp/eq	r0, r3
	bt	2f
	OR_FLAG	9f
	cmp/pz	r0
	mov	#0, r0
	bf	2f
	mov	#-1, r0
	extu.w	r0, r0
2:	rts
	 mov.l	@r15+, r3
	.align	2
8:	.long	0x00400000
9:	.long	0x80040000

/* Division overflow. fr2 = 2 * 0x1ffff */
	.align	2
fix_div:
	OR_FLAG	8f
	mov.l	r0, @-r15
	mov.l	9f, r0
	lds	r0, fpul
	fsts	fpul, fr2
	rts
	 mov.l	@r15+, r0
	.align	2
8:	.long	0x80020000
9:	.long	0x487fff80

/* r0 = SX or SY + 0x400, outside of 0..0x7ff: limG, and MAC0 overflow */
.macro FIX_SXY name, bits
	.align	2
\name:
	OR_FLAG	8f
	mov.l	r3, @-r15
	mov	r0, r3
	add	#-128, r3
	add	#-128, r3
	add	#-128, r3
	add	#-128, r3
	add	#-128, r3
	add	#-128, r3
	add	#-128, r3
	add	#-128, r3
	mov	r3, r0
	exts.w	r3, r3
	cmp/eq	r0, r3
	bt	2f
	cmp/pz	r0
	bf	1f
	OR_FLAG	9f
	bra	2f
	 nop
1:	OR_FLAG	10f
2:	cmp/pz	r0
	mov	#0, r0
	bf	3f
	mov.w	7f, r0
3:	rts
	 mov.l	@r15+, r3
7:	.word	0x7ff
	.align	2
8:	.long	\bits
9:	.long	0x80010000
10:	.long	0x80008000
.endm

	FIX_SXY	fix_sx, 0x80004000
	FIX_SXY	fix_sy, 0x80002000

	FIX_ALL	rtp

	RTP	0, 0, 1, 0, 1
	RTP	0, 0, 1, 1, 1
	RTP	0, 0, 0, 0, 1
	RTP	0, 0, 0, 1, 1

/* ---- MVMVA ---- */

.macro MVMVA_ROW n, sf, lm, tr
	clrmac
	mac.w	@r5+, @r6+
	mac.w	@r5+, @r6+
	mac.w	@r5+, @r6+
	add	#-6, r5
	sts	macl, r0
	.if \sf
	sts	mach, r1
	shld	r2, r0
	shld	r8, r1
	or	r1, r0
	.endif
	.if \tr
	mov.l	@r7+, r1
	.if \sf == 0
	SHLL12	r1
	.endif
	add	r1, r0
	.endif
	mov.l	r0, @(MAC(\n) - 64, r3)
	CHECK_IR 1\n\()f, \lm
2\n:	mov.l	r0, @(IR(\n), r4)
.endm

/* The vector is V0-V2, or IR1-IR3 if ir = 1. The translation vector is TR or
 * BK, or none if tr = 0.
 *   r2 -12   r3 file + 64   r5 vector   r6 matrix   r7 translation   r8 20 */
.macro MVMVA name, sf, lm, ir, tr
FUNC \name
	mov	r5, r0
	mov	r4, r3
	shlr8	r0
	add	#64, r3
	mov	r0, r7
	shlr2	r0
	mov.l	r8, @-r15
	shlr2	r0
	mov	r0, r5
	and	#0x60, r0		/* the matrix number * 32 */
	mov	r0, r6
	add	#(ROT - 64), r6
	add	r3, r6
	.if \ir
	mov.l	@(IR(3), r4), r0
	mov.l	@(IR(2), r4), r1
	mov.l	r0, @-r15
	mov.l	@(IR(1), r4), r0
	shll16	r1
	extu.w	r0, r0
	or	r1, r0
	mov.l	r0, @-r15
	mov	r15, r5
	.else
	mov	r5, r0
	and	#0x18, r0		/* the vector number * 8 */
	mov	r0, r5
	add	r4, r5
	.endif
	.if \tr
	mov	r7, r0
	and	#0x20, r0		/* the translation vector number * 32 */
	mov	r0, r7
	add	#(TR - 64), r7
	add	r3, r7
	.endif
	mov	#-12, r2
	fldi0	fr0
	mov	#20, r8
	.irp n, 1, 2, 3
	MVMVA_ROW \n, \sf, \lm, \tr
	.endr
	STORE_FLAG
	.if \ir
	add	#8, r15
	.endif
	rts
	 mov.l	@r15+, r8
	.irp n, 1, 2, 3
	IR_STUB	\n, \lm, mvmva
	.endr
.endm

	.irp	sf, 0, 1
	.irp	lm, 0, 1
	MVMVA	gte_sh4_mvmva_v_sf\sf\()lm\lm, \sf, \lm, 0, 1
	MVMVA	gte_sh4_mvmva_ir_sf\sf\()lm\lm, \sf, \lm, 1, 1
	MVMVA	gte_sh4_mvmva_v_notr_sf\sf\()lm\lm, \sf, \lm, 0, 0
	MVMVA	gte_sh4_mvmva_ir_notr_sf\sf\()lm\lm, \sf, \lm, 1, 0
	.endr
	.endr

	FIX_ALL	mvmva

/* The encodings with matrix 3 (garbage) or with translation vector 2 (FC, which
 * the hardware gets wrong: only the first column counts as far as FLAG goes,
 * and then it is dropped from the result.)
 *   r2  -12 or 0   r3 file + 64    r5 vector   r6 matrix   r7 translation
 *   r8  20 or -32  r9 12 - 12 * sf  r10 lm      r11 1 if FC */
FUNC gte_sh4_mvmva_bugged
	mov.l	r8, @-r15
	mov	r4, r3
	mov.l	r9, @-r15
	add	#64, r3
	mov.l	r10, @-r15
	mov	#-32, r8
	mov.l	r11, @-r15
	mov	#12, r9
	add	#-32, r15		/* 0: matrix, 20: vector */
	mov	r5, r0
	shlr16	r0
	tst	#8, r0
	mov	#0, r2
	bt	1f
	mov	#-12, r2
	mov	#20, r8
	mov	#0, r9
1:	mov	r5, r0
	shlr8	r0
	mov	r0, r7
	and	#4, r0
	mov	r0, r10
	mov	r7, r0
	shlr2	r0
	shlr2	r0
	mov	r0, r11
	and	#0x60, r0
	cmp/eq	#0x60, r0
	bt	2f
	mov	r0, r6
	add	#(ROT - 64), r6
	bra	3f
	 add	r3, r6
2:	mov.l	@(RGBC, r4), r0
	extu.b	r0, r0
	shll2	r0
	shll2	r0
	mov.w	r0, @(2, r15)
	neg	r0, r0
	mov.w	r0, @(0, r15)
	mov.l	@(IR(0), r4), r0
	mov.w	r0, @(4, r15)
	mov	r3, r6
	add	#(ROT - 64), r6
	mov.w	@(4, r6), r0		/* R13 */
	mov.w	r0, @(6, r15)
	mov.w	r0, @(8, r15)
	mov.w	r0, @(10, r15)
	mov.w	@(8, r6), r0		/* R22 */
	mov.w	r0, @(12, r15)
	mov.w	r0, @(14, r15)
	mov.w	r0, @(16, r15)
	mov	r15, r6
3:	mov	r11, r0
	and	#0x18, r0
	cmp/eq	#0x18, r0
	bt	4f
	mov	r0, r5
	bra	5f
	 add	r4, r5
4:	mov	r15, r5
	add	#20, r5
	mov.l	@(IR(1), r4), r0
	mov.w	r0, @(0, r5)
	mov.l	@(IR(2), r4), r0
	mov.w	r0, @(2, r5)
	mov.l	@(IR(3), r4), r0
	mov.w	r0, @(4, r5)
5:	mov	r7, r0
	and	#0x60, r0
	mov	r0, r7
	add	#(TR - 64), r7
	add	r3, r7
	cmp/eq	#0x40, r0
	movt	r11
	cmp/eq	#0x60, r0
	bf	6f
	mova	80f, r0
	mov	r0, r7
6:	fldi0	fr0
	.irp n, 1, 2, 3
	clrmac
	mac.w	@r5+, @r6+
	tst	r11, r11
	bt	3\n\()f
	/* FC: the first column, for the flags */
	sts	macl, r0
	sts	mach, r1
	shld	r2, r0
	shld	r8, r1
	or	r1, r0
	mov.l	@r7, r1
	shld	r9, r1
	add	r1, r0
	exts.w	r0, r1
	cmp/eq	r1, r0
	bt	4\n\()f
	bra	1\n\()f
	 nop
4\n:	clrmac
3\n:	mac.w	@r5+, @r6+
	mac.w	@r5+, @r6+
	add	#-6, r5
	sts	macl, r0
	sts	mach, r1
	shld	r2, r0
	shld	r8, r1
	or	r1, r0
	mov.l	@r7+, r1
	shld	r9, r1
	tst	r11, r11
	bf	5\n\()f
	add	r1, r0
5\n:	mov.l	r0, @(MAC(\n) - 64, r3)
	exts.w	r0, r1
	cmp/eq	r1, r0
	bf	6\n\()f
	tst	r10, r10
	bt	7\n\()f
	cmp/pz	r0
	bt	7\n\()f
6\n:	sts.l	pr, @-r15
	tst	r10, r10
	bf	8\n\()f
	bsr	fix_ir\n\()_lm0_mvmva
	 nop
	bra	9\n\()f
	 nop
8\n:	bsr	fix_ir\n\()_lm1_mvmva
	 nop
9\n:	lds.l	@r15+, pr
7\n:	mov.l	r0, @(IR(\n), r4)
	.endr
	STORE_FLAG
	add	#32, r15
	mov.l	@r15+, r11
	mov.l	@r15+, r10
	mov.l	@r15+, r9
	rts
	 mov.l	@r15+, r8
	.irp n, 1, 2, 3
	STUB	1\n, fix_ir\n\()_lm0_mvmva, 4\n\()b
	.endr
	.align	2
80:	.long	0, 0, 0

/* ---- The commands without a matrix product ----
 *
 *   r2 file + 80 (RGB0)   r3 IR0   r5 -12   r7 far colour   r0, r1, r6 scratch */

/* RGB0 = RGB1, RGB1 = RGB2, RGB2 = RGBC */
.macro RGB_FIFO
	mov	r4, r2
	add	#RGB(0), r2
	mov.l	@(4, r2), r0
	mov.l	@(8, r2), r1
	mov.l	r0, @(0, r2)
	mov.l	@(RGBC, r4), r0
	mov.l	r1, @(4, r2)
	mov.l	r0, @(8, r2)
.endm

/* r0 is MACn: store it, then IRn, and the colour in RGBv */
.macro OUTPUT n, lm, v=2
	mov.l	r0, @(MAC(\n) - RGB(0), r2)
	mov	r0, r6
	CHECK_IR 1\n\()f, \lm
2\n:	mov.l	r0, @(IR(\n), r4)
	mov	#-4, r1
	mov	r6, r0
	shad	r1, r0
	extu.b	r0, r1
	cmp/eq	r1, r0
	bf	3\n\()f
4\n:	mov.b	r0, @(4 * \v + \n - 1, r2)
.endm

.macro OUTPUT_STUBS n, lm, s
	STUB	1\n, fix_ir\n\()_lm\lm\()_\s, 2\n\()b
	STUB	3\n, fix_rgb\n\()_\s, 4\n\()b
.endm

/* r0 = r6 interpolated towards FCn by IR0. Clobbers r1. */
.macro DEPTH_CUE n, sf
	mov.l	@r7+, r0
	neg	r6, r1
	.if \sf
	shad	r5, r1
	.else
	SHLL12	r0
	.endif
	add	r1, r0
	CHECK_IR 5\n\()f, 0
6\n:	muls.w	r3, r0
	sts	macl, r0
	add	r6, r0
	.if \sf
	shad	r5, r0
	.endif
.endm

.macro DEPTH_CUE_STUB n, s
	STUB	5\n, fix_ir\n\()_lm0_\s, 6\n\()b
.endm

.macro FAR_COLOR
	mov	#(FC / 4), r7
	shll2	r7
	add	r4, r7
.endm

.macro SQR_ROW n, sf, lm
	mov.l	@(IR(\n), r4), r0
	muls.w	r0, r0
	sts	macl, r0
	.if \sf
	shad	r5, r0
	.endif
	mov.l	r0, @(MAC(\n) - RGB(0), r2)
	CHECK_IR 1\n\()f, \lm
2\n:	mov.l	r0, @(IR(\n), r4)
.endm

.macro SQR name, sf, lm, s
FUNC \name
	mov	r4, r2
	fldi0	fr0
	add	#RGB(0), r2
	mov	#-12, r5
	.irp n, 1, 2, 3
	SQR_ROW	\n, \sf, \lm
	.endr
	STORE_FLAG
	rts
	 nop
	.irp n, 1, 2, 3
	IR_STUB	\n, \lm, \s
	.endr
.endm

/* MACn = (a * IRx - b * IRy) >> shift */
.macro OP_ROW n, a, irx, b, iry, sf, lm
	muls.w	\a, \irx
	sts	macl, r0
	muls.w	\b, \iry
	sts	macl, r1
	sub	r1, r0
	.if \sf
	mov	#-12, r1
	shad	r1, r0
	.endif
	mov.l	r0, @(MAC(\n) - 100, r4)
	CHECK_IR 1\n\()f, \lm
2\n:
.endm

.macro OP name, sf, lm, s
FUNC \name
	mov.l	@(IR(1), r4), r5
	mov.l	@(IR(2), r4), r6
	mov.l	@(IR(3), r4), r7
	mov.l	r8, @-r15
	add	#100, r4
	fldi0	fr0
	mov.l	@(ROT - 100, r4), r1	/* R11 */
	mov.l	@(ROT + 8 - 100, r4), r2	/* R22 */
	mov.l	@(ROT + 16 - 100, r4), r3	/* R33 */
	mov	r1, r8
	OP_ROW	1, r2, r7, r3, r6, \sf, \lm
	mov.l	r9, @-r15
	mov	r0, r9
	OP_ROW	2, r3, r5, r8, r7, \sf, \lm
	mov	r0, r7
	OP_ROW	3, r8, r6, r2, r5, \sf, \lm
	add	#-100, r4
	mov.l	r9, @(IR(1), r4)
	mov.l	r7, @(IR(2), r4)
	mov.l	r0, @(IR(3), r4)
	STORE_FLAG
	mov.l	@r15+, r9
	rts
	 mov.l	@r15+, r8
	.irp n, 1, 2, 3
	IR_STUB	\n, \lm, \s
	.endr
.endm

/* GPF and GPL */
.macro GP name, sf, lm, s, acc
FUNC \name
	RGB_FIFO
	mov.l	@(IR(0), r4), r3
	mov	#-12, r5
	fldi0	fr0
	.irp n, 1, 2, 3
	mov.l	@(IR(\n), r4), r0
	muls.w	r3, r0
	.if \acc
	mov.l	@(MAC(\n) - RGB(0), r2), r1
	.endif
	sts	macl, r0
	.if \sf
	shad	r5, r0
	.endif
	.if \acc
	add	r1, r0
	.endif
	OUTPUT	\n, \lm
	.endr
	STORE_FLAG
	rts
	 nop
	.irp n, 1, 2, 3
	OUTPUT_STUBS \n, \lm, \s
	.endr
.endm

/* src: 0 = DPCS, 1 = INTPL, 2 = DCPL */
.macro CUE name, sf, lm, s, src
FUNC \name
	RGB_FIFO
	FAR_COLOR
	mov.l	@(IR(0), r4), r3
	mov	#-12, r5
	fldi0	fr0
	.irp n, 1, 2, 3
	.if \src == 1
	mov.l	@(IR(\n), r4), r6
	exts.w	r6, r6
	SHLL12	r6
	.else
	mov.l	@(RGBC, r4), r6
	.if \n == 2
	shlr8	r6
	.elseif \n == 3
	shlr16	r6
	.endif
	extu.b	r6, r6
	.if \src == 0
	shll16	r6
	.else
	mov.l	@(IR(\n), r4), r0
	muls.w	r6, r0
	sts	macl, r6
	shll2	r6
	shll2	r6
	.endif
	.endif
	DEPTH_CUE \n, \sf
	OUTPUT	\n, \lm
	.if \n == 2
	/* Halfway, to keep the stubs within the reach of bt and bf */
	bra	90f
	 nop
	.irp m, 1, 2
	DEPTH_CUE_STUB \m, \s
	OUTPUT_STUBS \m, \lm, \s
	.endr
90:
	.endif
	.endr
	STORE_FLAG
	rts
	 nop
	DEPTH_CUE_STUB 3, \s
	OUTPUT_STUBS 3, \lm, \s
.endm

.macro DPCT name, sf, lm, s
FUNC \name
	mov	r4, r2
	add	#RGB(0), r2
	mov.l	@(IR(0), r4), r3
	mov	#-12, r5
	fldi0	fr0
	.irp v, 0, 1, 2
	FAR_COLOR
	.irp n, 1, 2, 3
	mov.l	@(4 * \v, r2), r6
	.if \n == 2
	shlr8	r6
	.elseif \n == 3
	shlr16	r6
	.endif
	extu.b	r6, r6
	shll16	r6
	DEPTH_CUE \n, \sf
	OUTPUT	\n, \lm, \v
	.if \n == 2
	bra	90f
	 nop
	.irp m, 1, 2
	DEPTH_CUE_STUB \m, \s
	OUTPUT_STUBS \m, \lm, \s
	.endr
90:
	.endif
	.endr
	mov.l	@(RGBC, r4), r0
	shlr16	r0
	shlr8	r0
	bra	91f
	 mov.b	r0, @(4 * \v + 3, r2)
	DEPTH_CUE_STUB 3, \s
	OUTPUT_STUBS 3, \lm, \s
91:
	.endr
	STORE_FLAG
	rts
	 nop
.endm

/* ---- The lighting commands ----
 *
 * mode:  0 = NCS and NCT, 1 = NCCS, NCCT and CC, 2 = NCDS, NCDT and CDP
 * light: 0 for CC and CDP, which start from IR1-IR3
 *
 *   r2  RGB output, advances   r3  vertices left     r4  file
 *   r5  vertices, advances     r6  matrices          r7  -8, or scratch
 *   r8  -12                    r9  20                r10 0x7fff
 *   r11 RGBC                   r12 &BK, FC is 32 bytes further
 *   r13 the light, on stack    r14 file + 64 */

/* As CHECK_IR, but r10 makes it cheaper with lm = 1 */
.macro CHECK_IR_R10 stub, lm
	.if \lm
	cmp/hi	r10, r0
	bt	\stub
	.else
	exts.w	r0, r1
	cmp/eq	r1, r0
	bf	\stub
	.endif
.endm

.macro COLOR_ROW id, n, mode, sf, lm
	ROW	r13, r6, r8, r9, \sf
	mov.l	@(4 * (\n - 1), r12), r1	/* BK */
	.if \sf == 0
	SHLL12	r1
	.endif
	add	r1, r0
	.if \mode
	CHECK_IR_R10 .L\id\()_a\n, \lm
.L\id\()_b\n:	extu.b	r11, r1
	muls.w	r1, r0
	shlr8	r11
	sts	macl, r0
	.endif
	.if \mode == 1
	.if \sf
	shad	r7, r0			/* 4 left, 12 right */
	.else
	shll2	r0
	shll2	r0
	.endif
	.elseif \mode == 2
	shll2	r0
	shll2	r0
	mov	r0, r7
	neg	r0, r1
	mov.l	@(FC - BK + 4 * (\n - 1), r12), r0
	.if \sf
	shad	r8, r1
	.else
	SHLL12	r0
	.endif
	add	r1, r0
	CHECK_IR .L\id\()_c\n, 0
.L\id\()_d\n:	mov.l	@(IR(0), r4), r1
	muls.w	r1, r0
	sts	macl, r0
	add	r7, r0
	.if \sf
	shad	r8, r0
	.endif
	.endif
	mov.l	r0, @(MAC(\n) - 64, r14)
	.if (\mode == 1) && \sf
	mov.l	r0, @(IR(\n), r4)	/* It always fits */
	.else
	mov	r0, r7
	CHECK_IR_R10 .L\id\()_e\n, \lm
.L\id\()_f\n:	mov.l	r0, @(IR(\n), r4)
	mov	r7, r0
	.endif
	mov	#-4, r1
	shad	r1, r0
	extu.b	r0, r1
	cmp/eq	r1, r0
	bf	.L\id\()_g\n
.L\id\()_h\n:	mov.b	r0, @(\n - 1, r2)
.endm

.macro COLOR_STUBS id, n, mode, sf, lm, s
	.if \mode
	STUB	.L\id\()_a\n, fix_ir\n\()_lm\lm\()_\s, .L\id\()_b\n
	.endif
	.if \mode == 2
	STUB	.L\id\()_c\n, fix_ir\n\()_lm0_\s, .L\id\()_d\n
	.endif
	.if (\mode <> 1) || (\sf == 0)
	STUB	.L\id\()_e\n, fix_ir\n\()_lm\lm\()_\s, .L\id\()_f\n
	.endif
	STUB	.L\id\()_g\n, fix_rgb\n\()_\s, .L\id\()_h\n
.endm

.macro LIGHTING name, sf, lm, s, mode, count, light=1
FUNC \name
	mov.l	r8, @-r15
	mov	r4, r5
	mov.l	r9, @-r15
	mov	#-12, r8
	mov.l	r10, @-r15
	mov	#20, r9
	mov.l	r11, @-r15
	mov	#-1, r10
	mov.l	r12, @-r15
	shlr16	r10
	mov.l	r13, @-r15
	mov	r4, r12
	mov.l	r14, @-r15
	mov	r4, r14
	add	#64, r14
	mov	r4, r2
	add	#-8, r15
	shlr	r10
	mov	r14, r6
	add	#RGB(0), r2
	mov	r15, r13
	add	#(LIGHT - 64), r6
	.if \count == 1
	mov.l	@(4, r2), r0
	mov.l	@(8, r2), r1
	mov.l	r0, @r2
	mov.l	r1, @(4, r2)
	add	#8, r2
	.endif
	add	#90, r12
	fldi0	fr0
	add	#(BK - 90), r12
	mov	#-8, r7
	.if \light
	bra	10f
	 mov	#\count, r3

	STUB	91, fix_ir1_lm\lm\()_\s, 92f
	STUB	93, fix_ir2_lm\lm\()_\s, 94f
	STUB	95, fix_ir3_lm\lm\()_\s, 96f
	COLOR_STUBS \name, 1, \mode, \sf, \lm, \s

10:
	.irp n, 1, 2, 3
	ROW	r5, r6, r8, r9, \sf
	.if \n == 1
	CHECK_IR_R10 91b, \lm
92:	mov.w	r0, @(0, r13)
	.elseif \n == 2
	CHECK_IR_R10 93b, \lm
94:	mov.w	r0, @(2, r13)
	.else
	CHECK_IR_R10 95b, \lm
96:	mov.w	r0, @(4, r13)
	.endif
	.endr
	add	#(COLOR - LIGHT - 18), r6
	.else
	add	#(COLOR - LIGHT), r6
	mov.l	@(IR(1), r4), r0
	mov.w	r0, @(0, r13)
	mov.l	@(IR(2), r4), r0
	mov.w	r0, @(2, r13)
	mov.l	@(IR(3), r4), r0
	bra	10f
	 mov.w	r0, @(4, r13)
	COLOR_STUBS \name, 1, \mode, \sf, \lm, \s
10:
	.endif
	mov.l	@(RGBC, r4), r11
	mov.l	r11, @r2
	COLOR_ROW \name, 1, \mode, \sf, \lm
	COLOR_ROW \name, 2, \mode, \sf, \lm
	COLOR_ROW \name, 3, \mode, \sf, \lm
	.if \count > 1
	add	#8, r5
	add	#4, r2
	dt	r3
	bt/s	97f
	 add	#(LIGHT - COLOR - 18), r6
	bra	10b
	 nop
97:
	.endif
	STORE_FLAG
	add	#8, r15
	mov.l	@r15+, r14
	mov.l	@r15+, r13
	mov.l	@r15+, r12
	mov.l	@r15+, r11
	mov.l	@r15+, r10
	mov.l	@r15+, r9
	rts
	 mov.l	@r15+, r8
	COLOR_STUBS \name, 2, \mode, \sf, \lm, \s
	COLOR_STUBS \name, 3, \mode, \sf, \lm, \s
.endm

.macro ALL sf, lm
	CUE	gte_sh4_dpcs_sf\sf\()lm\lm, \sf, \lm, sf\sf\()lm\lm, 0
	CUE	gte_sh4_intpl_sf\sf\()lm\lm, \sf, \lm, sf\sf\()lm\lm, 1
	CUE	gte_sh4_dcpl_sf\sf\()lm\lm, \sf, \lm, sf\sf\()lm\lm, 2
	LIGHTING gte_sh4_ncct_sf\sf\()lm\lm, \sf, \lm, sf\sf\()lm\lm, 1, 3
	LIGHTING gte_sh4_nccs_sf\sf\()lm\lm, \sf, \lm, sf\sf\()lm\lm, 1, 1
	LIGHTING gte_sh4_ncdt_sf\sf\()lm\lm, \sf, \lm, sf\sf\()lm\lm, 2, 3
	LIGHTING gte_sh4_ncds_sf\sf\()lm\lm, \sf, \lm, sf\sf\()lm\lm, 2, 1

	FIX_ALL	sf\sf\()lm\lm

	LIGHTING gte_sh4_nct_sf\sf\()lm\lm, \sf, \lm, sf\sf\()lm\lm, 0, 3
	LIGHTING gte_sh4_ncs_sf\sf\()lm\lm, \sf, \lm, sf\sf\()lm\lm, 0, 1
	LIGHTING gte_sh4_cc_sf\sf\()lm\lm, \sf, \lm, sf\sf\()lm\lm, 1, 1, 0
	LIGHTING gte_sh4_cdp_sf\sf\()lm\lm, \sf, \lm, sf\sf\()lm\lm, 2, 1, 0
	SQR	gte_sh4_sqr_sf\sf\()lm\lm, \sf, \lm, sf\sf\()lm\lm
	OP	gte_sh4_op_sf\sf\()lm\lm, \sf, \lm, sf\sf\()lm\lm
	GP	gte_sh4_gpf_sf\sf\()lm\lm, \sf, \lm, sf\sf\()lm\lm, 0
	GP	gte_sh4_gpl_sf\sf\()lm\lm, \sf, \lm, sf\sf\()lm\lm, 1
	DPCT	gte_sh4_dpct_sf\sf\()lm\lm, \sf, \lm, sf\sf\()lm\lm
.endm

	ALL	1, 1
	ALL	1, 0
	ALL	0, 1
	ALL	0, 0

/* NCT, NCCT, NCDS and NCDT with sf = 1 and lm = 1, on the FPU. The other lighting
 * commands do too little for this to be faster than the integer version.
 *
 * With lm = 1, all that comes out of the light matrix is positive or zero. The
 * light color matrix and the background color are positive too, in practice. So
 * the second product has nothing to clamp, and what follows can be merged in
 * its matrix. For each component:
 *
 *   MAC = (LC * IR + BK) * k + d
 *
 *   NCT               k = 1                      d = 0
 *   NCCT              k = RGB / 256              d = 0
 *   NCDS, NCDT        k = RGB / 256 * (1 - IR0)  d = FC * IR0
 *
 * The integer version does the command if something is negative or so big that
 * it might have to be clamped. Nothing is written before that is known. The
 * colors may be off by one, and MAC1-3 and IR1-3, which are 16 times as precise,
 * by two or a bit more with strong lights.
 *
 *   r4  file        r5 the vertices, then the fourth column of the matrix
 *   r6  descriptor: integer version, function that computes k and d, count
 *       then the color FIFO
 *   r7  FLAG        r8  count     r10 CODE
 *   fv4, fv8, fv12  the matrix, by rows
 *   macl            the stack pointer, after the registers are saved */

/* Convert nine 16-bit values from r0. The first two are in r1 and r2. */
.macro LOAD_ROWS mul0, mul1, mul2
	mov.w	@r0+, r1
	mov.w	@r0+, r2
	.irp	n, 0, 1, 2
	.if \n == 0
	LOAD_ROW fr4, fr5, fr6, \mul0
	.elseif \n == 1
	LOAD_ROW fr8, fr9, fr10, \mul1
	.else
	LOAD_ROW fr12, fr13, fr14, \mul2, 1
	.endif
	.endr
.endm

.macro LOAD_ROW a, b, c, mul, last=0
	lds	r1, fpul
	mov.w	@r0+, r3
	float	fpul, \a
	lds	r2, fpul
	.if \last == 0
	mov.w	@r0+, r1
	.endif
	float	fpul, \b
	lds	r3, fpul
	.if \last == 0
	mov.w	@r0+, r2
	.endif
	float	fpul, \c
	.ifnc \mul, none
	fmul	\mul, \a
	fmul	\mul, \b
	fmul	\mul, \c
	.endif
.endm

	.balign	32
light_fpu:
	mov	#(BK / 4), r0
	mov	#-32, r3
	shll2	r0
	shll8	r3			/* 0xffffe000 */
	add	r4, r0
	mov.l	@r0+, r1
	mov.l	@r0+, r2
	mov.l	@r0+, r5
	or	r2, r1
	mov.l	@r0+, r2
	or	r5, r1
	mov.l	@r0+, r5
	tst	r3, r1
	mov.l	@r0+, r1
	or	r5, r2
	mov.l	@r0+, r5
	bf	light_int
	mov.l	80f, r3			/* 0xe000e000 */
	or	r1, r2
	mov.l	@r0, r1
	or	r5, r2
	or	r1, r2
	tst	r3, r2
	bt	1f
light_int:
	mov.l	@r6, r0
	jmp	@r0
	 nop

1:	mov.l	r8, @-r15
	mov.l	r9, @-r15
	mov.l	r10, @-r15
	fmov.s	fr12, @-r15
	fmov.s	fr13, @-r15
	fmov.s	fr14, @-r15
	fmov.s	fr15, @-r15
	mov.l	@(8, r6), r8
	lds	r15, macl
	add	#-12, r15
	mov	#0, r7

	/* IR1-3 = the light matrix * the vertices, starting with the last one */
	mov	#(LIGHT / 4), r0
	mov	r8, r5
	shll2	r0
	add	#-1, r5
	add	r4, r0
	shll2	r5
	LOAD_ROWS none, none, none
	shll	r5
	fldi0	fr3
	add	r4, r5
	fldi0	fr7
	mova	81f, r0
	fldi0	fr11
	mov	r0, r3
	fldi0	fr15

10:	mov.w	@r5+, r0
	mov.w	@r5+, r1
	lds	r0, fpul
	mov.w	@r5+, r2
	float	fpul, fr0
	lds	r1, fpul
	add	#-14, r5
	float	fpul, fr1
	lds	r2, fpul
	float	fpul, fr2
	fipr	fv0, fv4
	fipr	fv0, fv8
	fipr	fv0, fv12
	fmov.s	@r3, fr1		/* 3.0 */
	fcmp/gt	fr7, fr3
	bt	20f
11:	fcmp/gt	fr11, fr3
	fmov	fr7, fr0
	bt	21f
12:	fcmp/gt	fr15, fr3
	fadd	fr11, fr0
	bt	22f
13:	fmov.s	fr15, @-r15
	fmov.s	fr11, @-r15
	fadd	fr15, fr0
	fmov.s	fr7, @-r15
	fcmp/gt	fr1, fr0
	bt	light_undo
	dt	r8
	bf	10b
	mov.l	@(4, r6), r0
	mov.l	@(8, r6), r8
	jmp	@r0
	 mov.l	@(RGBC, r4), r10

20:	mov.l	83f, r0
	fldi0	fr7
	bra	11b
	 or	r0, r7
21:	mov.l	84f, r0
	fldi0	fr11
	bra	12b
	 or	r0, r7
22:	mov.l	85f, r0
	fldi0	fr15
	bra	13b
	 or	r0, r7

light_undo:
	sts	macl, r15
	fmov.s	@r15+, fr15
	fmov.s	@r15+, fr14
	fmov.s	@r15+, fr13
	fmov.s	@r15+, fr12
	mov.l	@r15+, r10
	mov.l	@r15+, r9
	bra	light_int
	 mov.l	@r15+, r8

	.align	2
80:	.long	0xe000e000
81:	.long	0x4c3ffc00		/* 12287 * 4096 */
83:	.long	0x81000000
84:	.long	0x80800000
85:	.long	0x00400000

	/* k in fr0-2, d in fr7, fr11 and fr15. d also makes sure that what is not
	 * exact is not rounded down to the unit below. */
	.align	2
light_plain:
	mova	82f, r0
	fmov.s	@r0+, fr7		/* 1 / 128 */
	fmov.s	@r0, fr0		/* 1 / (4096 * 4096) */
	fmov	fr7, fr11
	fmov	fr7, fr15
	fmov	fr0, fr1
	bra	light_loop
	 fmov	fr0, fr2

	.align	2
light_depth:
	mov.l	@(IR(0), r4), r1
	mov	#16, r2
	mov	#(FC / 4), r0
	exts.w	r1, r1
	shll2	r0
	shll8	r2
	add	r4, r0
	cmp/hi	r2, r1
	mov.l	@r0+, r2
	bt	light_undo
	mov.l	@r0+, r3
	mov	r2, r5
	mov.l	@r0, r9
	or	r3, r5
	mov	#-128, r0
	or	r9, r5
	shll8	r0
	tst	r0, r5			/* 0xffff8000 */
	mova	82f, r0
	bf	light_undo
	lds	r1, fpul
	fmov.s	@r0, fr7		/* 1 / 128 */
	add	#8, r0
	float	fpul, fr0
	fmov.s	@r0+, fr1		/* 1 / 4096 */
	lds	r2, fpul
	fmov	fr7, fr11
	float	fpul, fr4
	lds	r3, fpul
	fmov	fr7, fr15
	fmul	fr1, fr0
	float	fpul, fr5
	lds	r9, fpul
	fmov.s	@r0, fr2		/* 1 / (4096 * 4096 * 256) */
	float	fpul, fr6
	fldi1	fr3
	fmac	fr0, fr4, fr7
	fsub	fr0, fr3
	fmac	fr0, fr5, fr11
	fmac	fr0, fr6, fr15
	bra	light_rgb
	 fmul	fr2, fr3

	.align	2
light_color:
	mova	82f, r0
	fmov.s	@r0, fr7		/* 1 / 128 */
	add	#12, r0
	fmov.s	@r0, fr3		/* 1 / (4096 * 4096 * 256) */
	fmov	fr7, fr11
	fmov	fr7, fr15
light_rgb:
	extu.b	r10, r1
	mov	r10, r2
	lds	r1, fpul
	shlr8	r2
	float	fpul, fr0
	extu.b	r2, r1
	shlr8	r2
	lds	r1, fpul
	extu.b	r2, r1
	float	fpul, fr1
	fmul	fr3, fr0
	lds	r1, fpul
	fmul	fr3, fr1
	float	fpul, fr2
	fmul	fr3, fr2

light_loop:
	/* The fourth column: BK * k + d */
	mova	87f, r0
	fmov.s	@r0, fr3		/* 4096 * 4096 */
	mov	#(BK / 4), r0
	shll2	r0
	add	r4, r0
	mov.l	@r0+, r1
	mov.l	@r0+, r2
	mov.l	@r0+, r3
	lds	r1, fpul
	float	fpul, fr4
	lds	r2, fpul
	float	fpul, fr5
	lds	r3, fpul
	fmul	fr3, fr4
	float	fpul, fr6
	fmul	fr3, fr5
	sts	macl, r5
	fmul	fr3, fr6
	fmac	fr0, fr4, fr7
	fmul	fr1, fr5
	fmul	fr2, fr6
	fadd	fr5, fr11
	fadd	fr6, fr15
	fmov.s	fr7, @-r5
	mov	#-1, r3
	fmov.s	fr11, @-r5
	shll16	r3
	fmov.s	fr15, @-r5
	shll8	r3			/* 0xff000000 */
	and	r3, r10
	LOAD_ROWS fr0, fr1, fr2
	fldi1	fr3

	mov.l	@(8, r6), r0
	mov	r4, r6
	cmp/eq	#3, r0
	add	#RGB(0), r6
	bt	30f
	mov.l	@(4, r6), r1
	mov	#1, r8
	mov.l	@(8, r6), r2
	mov.l	r1, @r6
	mov.l	r2, @(4, r6)
	add	#8, r6

30:	fmov.s	@r15+, fr0
	fmov.s	@r15+, fr1
	fmov.s	@r15+, fr2
	fipr	fv0, fv4
	fipr	fv0, fv8
	fipr	fv0, fv12
	mov.w	88f, r9			/* 0xfff */
	ftrc	fr7, fpul
	sts	fpul, r0
	ftrc	fr11, fpul
	sts	fpul, r1
	ftrc	fr15, fpul
	fmov.s	@r5+, fr15
	sts	fpul, r2
	mov	r0, r3
	fmov.s	@r5+, fr11
	or	r1, r3
	fmov.s	@r5+, fr7
	or	r2, r3
	add	#-12, r5
	cmp/hi	r9, r3
	mov	#-16, r9
	bt	40f
	mov	r9, r3
	and	r2, r3
	and	r1, r9
	shll8	r3
	or	r9, r3
	shll8	r3
	or	r0, r3
	shlr2	r3
	shlr2	r3
31:	or	r10, r3
	dt	r8
	mov.l	r3, @r6
	bf.s	30b
	 add	#4, r6

	mov	r4, r3
	mov.l	r0, @(IR(1), r4)
	add	#MAC(1), r3
	mov.l	r1, @(IR(2), r4)
	mov.l	r2, @(IR(3), r4)
	add	#12, r15
	mov.l	r0, @r3
	mov.l	r1, @(4, r3)
	mov.l	r2, @(8, r3)
	add	#(FLAG - MAC(1) - 52), r3
	fmov.s	@r15+, fr15
	mov.l	r7, @(52, r3)
	fmov.s	@r15+, fr14
	fmov.s	@r15+, fr13
	fmov.s	@r15+, fr12
	mov.l	@r15+, r10
	mov.l	@r15+, r9
	rts
	 mov.l	@r15+, r8

	/* A color is above 255 */
40:	lds	r0, mach
	mov	#0, r3
	.irp	reg, r2, r1, mach
	.ifc	\reg, mach
	sts	mach, r9
	mov.l	83f, r0
	.else
	mov	\reg, r9
	.ifc	\reg, r2
	mov.l	85f, r0
	.else
	mov.l	84f, r0
	.endif
	.endif
	shlr2	r9
	shll8	r3
	shlr2	r9
	lds	r0, fpul
	mov	#-1, r0
	extu.b	r0, r0
	cmp/hi	r0, r9
	bf	41f
	mov	r0, r9
	sts	fpul, r0
	or	r0, r7
41:	or	r9, r3
	.endr
	bra	31b
	 sts	mach, r0

88:	.word	0xfff
	.align	2
82:	.long	0x3c000000		/* 1 / 128 */
	.long	0x33800000		/* 1 / (4096 * 4096) */
	.long	0x39800000		/* 1 / 4096 */
	.long	0x2f800000		/* 1 / (4096 * 4096 * 256) */
83:	.long	0x00200000
84:	.long	0x00100000
85:	.long	0x00080000
87:	.long	0x4b800000		/* 4096 * 4096 */

	.purgem	LOAD_ROWS
	.purgem	LOAD_ROW

/* How NAME is done: the integer version, what computes k and d, the count */
.macro LIGHT_FPU name, int, kind, count
FUNC \name
	mova	1f, r0
	bra	light_fpu
	 mov	r0, r6
	.align	2
1:	.long	PREFIX\int, \kind, \count
.endm

	LIGHT_FPU gte_sh4_nct_fpu, gte_sh4_nct_sf1lm1, light_plain, 3
	LIGHT_FPU gte_sh4_ncct_fpu, gte_sh4_ncct_sf1lm1, light_color, 3
	LIGHT_FPU gte_sh4_ncds_fpu, gte_sh4_ncds_sf1lm1, light_depth, 1
	LIGHT_FPU gte_sh4_ncdt_fpu, gte_sh4_ncdt_sf1lm1, light_depth, 3
