/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * SH-4 assembly version of the GTE
 */

#ifndef __BLOOM_GTE_SH4_H
#define __BLOOM_GTE_SH4_H

/* The GTE keeps its matrix in XMTRX. Call this after using XMTRX for something
 * else, before running PSX code again. */
void gte_sh4_invalidate(void);

#endif /* __BLOOM_GTE_SH4_H */
