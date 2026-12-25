module qualification_interop
  use iso_c_binding
  use qualification_module
  implicit none
  interface
    function c_increment(value) bind(C, name="c_increment") result(answer)
      import c_int32_t
      integer(c_int32_t), value, intent(in) :: value
      integer(c_int32_t) :: answer
    end function c_increment
  end interface
contains
  integer(c_int32_t) function fortran_entry(value) bind(C, name="fortran_entry")
    integer(c_int32_t), value, intent(in) :: value
    if (storage_size(0_c_size_t) /= 32 .or. storage_size(0_c_long) /= 32 .or. &
        storage_size(0_c_unsigned_long) /= 32 .or. storage_size(0_c_intptr_t) /= 32 .or. &
        storage_size(0_c_ptrdiff_t) /= 32 .or. &
        storage_size(0_c_uintmax_t) /= 64) then
      fortran_entry = -1_c_int32_t
      return
    end if
    fortran_entry = add_one(c_increment(value))
  end function fortran_entry

  real(c_double) function fortran_scale(value) bind(C, name="fortran_scale")
    real(c_double), value, intent(in) :: value
    fortran_scale = value * 2.0_c_double
  end function fortran_scale

  real(c_float) function fortran_float(value) bind(C, name="fortran_float")
    real(c_float), value, intent(in) :: value
    fortran_float = value * 2.0_c_float
  end function fortran_float
end module qualification_interop
