// SPDX-License-Identifier: GPL-2.0-only
/*
 * Bloom!
 *
 * Copyright (C) 2027 Paul Cercueil <paul@crapouillou.net>
 */

#include <dc/matrix.h>
#include <lightrec.h>

#include "matrix.h"
#include "pvr.h"

enum bloom_matrix curr_matrix;

/* Defined in PCSX */
extern struct lightrec_state *lightrec_state;

__noinline
void bloom_set_curr_matrix(enum bloom_matrix matrix)
{
	const struct lightrec_registers *regs = lightrec_get_registers(lightrec_state);
	const s16 *cp2c16 = (const s16 *)regs->cp2.cp2c;
	const s32 *cp2c32 = (const s32 *)regs->cp2.cp2c;

	switch (matrix) {
	case MAT_IS_SCREEN_SCALE:
		mat_load(&(matrix_t) {
			{ screen_fw, 0.0f, 0.0f, 0.0f },
			{ 0.0f, screen_fh, 0.0f, 0.0f },
			{ 0.0f, 0.0f, 1.0f / 256.0f, 0.0f },
			{ 0.0f, 0.0f, 0.0f, 1.0f / 1024.0f },
		});
		break;
	case MAT_IS_RMATRIX:
		if (curr_matrix == matrix &&
		    !lightrec_get_and_reset_rmatrix_modified(lightrec_state)) {
			return;
		}

		mat_load(&(matrix_t) {
			{ (float)cp2c16[0] / 4096.0f, (float)cp2c16[3] / 4096.0f, (float)cp2c16[6] / 4096.0f, 0.0f },
			{ (float)cp2c16[1] / 4096.0f, (float)cp2c16[4] / 4096.0f, (float)cp2c16[7] / 4096.0f, 0.0f },
			{ (float)cp2c16[2] / 4096.0f, (float)cp2c16[5] / 4096.0f, (float)cp2c16[8] / 4096.0f, 0.0f },
			{ cp2c32[5], cp2c32[6], cp2c32[7], 0.0f },
		});
		break;
	case MAT_IS_LMATRIX:
		if (curr_matrix == matrix &&
		    !lightrec_get_and_reset_lmatrix_modified(lightrec_state)) {
			return;
		}

		mat_load(&(matrix_t) {
			{ (float)cp2c16[16] / 4096.0f, (float)cp2c16[19] / 4096.0f, (float)cp2c16[22] / 4096.0f, 0.0f },
			{ (float)cp2c16[17] / 4096.0f, (float)cp2c16[20] / 4096.0f, (float)cp2c16[23] / 4096.0f, 0.0f },
			{ (float)cp2c16[18] / 4096.0f, (float)cp2c16[21] / 4096.0f, (float)cp2c16[24] / 4096.0f, 0.0f },
			{ cp2c32[13], cp2c32[14], cp2c32[15], 0.0f },
		});
		break;
	case MAT_IS_CMATRIX:
		if (curr_matrix == matrix &&
		    !lightrec_get_and_reset_cmatrix_modified(lightrec_state)) {
			return;
		}

		mat_load(&(matrix_t) {
			{ (float)cp2c16[32] / 4096.0f, (float)cp2c16[35] / 4096.0f, (float)cp2c16[38] / 4096.0f, 0.0f },
			{ (float)cp2c16[33] / 4096.0f, (float)cp2c16[36] / 4096.0f, (float)cp2c16[39] / 4096.0f, 0.0f },
			{ (float)cp2c16[34] / 4096.0f, (float)cp2c16[37] / 4096.0f, (float)cp2c16[40] / 4096.0f, 0.0f },
			{ cp2c32[21], cp2c32[22], cp2c32[23], 0.0f },
		});
		break;
	case MAT_IS_NONE:
		break;
	}

	curr_matrix = matrix;
}
