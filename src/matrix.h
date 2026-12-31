/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * Bloom!
 *
 * Copyright (C) 2027 Paul Cercueil <paul@crapouillou.net>
 */

#ifndef __BLOOM_MATRIX_H
#define __BLOOM_MATRIX_H

#include <sys/cdefs.h>
__BEGIN_DECLS

typedef float v4sf_t __attribute__ ((vector_size (16), aligned (8)));

enum bloom_matrix {
	MAT_IS_NONE,
	MAT_IS_SCREEN_SCALE,
	MAT_IS_RMATRIX,
	MAT_IS_LMATRIX,
	MAT_IS_CMATRIX,
};

extern enum bloom_matrix curr_matrix;

void bloom_set_curr_matrix(enum bloom_matrix matrix);

__END_DECLS
#endif /* __BLOOM_MATRIX_H */
