# SPDX-License-Identifier: GPL-2.0-only

# Compares Bloom's GTE with PCSX's, and with C code that uses the FPU
add_executable(gte-test
	gte_test.c
	gte_float.c
	../src/gte_sh4.c
	../src/gte_sh4.S
	${PCSX_REAL_DIR}/libpcsxcore/gte.c
)
set_source_files_properties(
	${PCSX_REAL_DIR}/libpcsxcore/gte.c
	PROPERTIES COMPILE_DEFINITIONS gteGetHandler=gteGetHandler_c
)
# Give the C code its best chance
set_source_files_properties(
	gte_float.c
	PROPERTIES COMPILE_OPTIONS "-O3;-ffast-math"
)
target_include_directories(gte-test PRIVATE
	${PCSX_REAL_DIR}
	${PCSX_REAL_DIR}/include
)
target_compile_definitions(gte-test PRIVATE
	$<TARGET_PROPERTY:libpcsxcore,INTERFACE_COMPILE_DEFINITIONS>
)
