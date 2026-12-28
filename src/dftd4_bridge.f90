!> gfortran compiled bridge to those parts of the dftd4 Fortran API that are
!> not reachable through the plain C API.
!>
!> The NVHPC shim (`dftd4_shim.f90`) is compiled with nvfortran and therefore
!> cannot read the module files of the gcc/gfortran build of dftd4 (module
!> files are compiler specific).  Everything that is available in the C API
!> is called directly, only the lookup of rational damping parameters by
!> functional name has no C entry point and is wrapped here.
!>
!> This file is compiled with **gfortran** and linked together with the
!> static GCC build of libdftd4 into `libdftd4bridge.so`.
module dftd4_bridge
   use, intrinsic :: iso_c_binding
   use dftd4, only : damping_param, rational_damping_param, get_rational_damping
   implicit none
   private

   public :: bridge_get_rational_damping

contains

!> Look up the rational damping parameters of a functional
subroutine bridge_get_rational_damping(method, atm, found, s6, s8, s9, a1, &
      & a2, alp) bind(C, name="dftd4_bridge_get_rational_damping")

   !> Name of the functional, null terminated
   character(kind=c_char), intent(in) :: method(*)

   !> Select the ATM variant of the parameters (like the C API does)
   integer(c_int), value, intent(in) :: atm

   !> Non-zero if the functional is supported by the library
   integer(c_int), intent(out) :: found

   !> Scaling of the two-body term
   real(c_double), intent(out) :: s6

   !> Scaling of the three-body term
   real(c_double), intent(out) :: s8

   !> Scaling of the ATM term
   real(c_double), intent(out) :: s9

   !> Damping radius of the two-body term
   real(c_double), intent(out) :: a1

   !> Damping radius of the three-body term
   real(c_double), intent(out) :: a2

   !> Exponent of the zero damping function
   real(c_double), intent(out) :: alp

   character(len=:), allocatable :: name
   class(damping_param), allocatable :: param

   call c_to_f_string(method, name)

   if (atm /= 0_c_int) then
      call get_rational_damping(name, param, s9=1.0_c_double)
   else
      call get_rational_damping(name, param, s9=0.0_c_double)
   end if

   found = 0_c_int
   if (allocated(param)) then
      select type (param)
      type is (rational_damping_param)
         s6 = param%s6
         s8 = param%s8
         s9 = param%s9
         a1 = param%a1
         a2 = param%a2
         alp = param%alp
         found = 1_c_int
      end select
   end if

end subroutine bridge_get_rational_damping

!> Convert a null terminated C string to a Fortran character string
subroutine c_to_f_string(c_string, f_string)

   !> C string to convert
   character(kind=c_char), intent(in) :: c_string(*)

   !> Resulting Fortran string
   character(len=:), allocatable, intent(out) :: f_string

   integer :: i, n

   n = 0
   do while (c_string(n + 1) /= c_null_char)
      n = n + 1
   end do

   allocate (character(len=n) :: f_string)
   do i = 1, n
      f_string(i:i) = c_string(i)
   end do

end subroutine c_to_f_string

end module dftd4_bridge
