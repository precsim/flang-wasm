module qualification_module
  use iso_c_binding
  implicit none
contains
  integer(c_int32_t) function add_one(value)
    integer(c_int32_t), value, intent(in) :: value
    add_one = value + 1_c_int32_t
  end function add_one
end module qualification_module
