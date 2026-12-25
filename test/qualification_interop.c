#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>

_Static_assert(sizeof(int32_t) == 4, "integer ABI must be 32-bit");
_Static_assert(sizeof(float) == 4, "single precision ABI must be 32-bit");
_Static_assert(sizeof(double) == 8, "double precision ABI must be 64-bit");
_Static_assert(sizeof(void *) == 4, "target pointers must be wasm32");
_Static_assert(sizeof(size_t) == 4, "size_t must be 32-bit on wasm32");
_Static_assert(sizeof(long) == 4, "long must be 32-bit in the Emscripten ABI");
_Static_assert(sizeof(unsigned long) == 4, "unsigned long must be 32-bit in the Emscripten ABI");
_Static_assert(sizeof(intptr_t) == 4, "intptr_t must be 32-bit on wasm32");
_Static_assert(sizeof(ptrdiff_t) == 4, "ptrdiff_t must be 32-bit on wasm32");
_Static_assert(sizeof(uintmax_t) == 8, "uintmax_t must be 64-bit in the Emscripten ABI");

extern int32_t fortran_entry(int32_t value);
extern double fortran_scale(double value);
extern float fortran_float(float value);

int32_t c_increment(int32_t value) { return value + 1; }

int main(void) {
  if (fortran_entry(40) != 42) return 1;
  puts("c-to-fortran-and-fortran-to-c=pass");
  if (fabs(fortran_scale(21.0) - 42.0) > 1.0e-12) return 2;
  if (fabsf(fortran_float(1.5f) - 3.0f) > 1.0e-6f) return 3;
  puts("single-and-double-floating-point-abi=pass");
  puts("WASM_FLANG_INTEROP=pass");
  return 0;
}
