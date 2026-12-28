!> Repeated call test for the NVHPC shim.
!>
!> VASP evaluates the dispersion correction for every force evaluation, hence
!> the shim must not leak memory per call.  This program calls the full
!> sequence (structure, model, dispersion) many times and reports the resident
!> set size of the process before and after the loop.
program test_dftd4_leak
   use, intrinsic :: iso_c_binding
   use dftd4, only : structure_type, d4_model, realspace_cutoff, damping_param, &
      & rational_damping_param, new, new_d4_model, get_dispersion, &
      & get_rational_damping
   implicit none

   !> Water dimer in the gas phase (bohr)
   integer, parameter :: numbers(6) = [8, 1, 1, 8, 1, 1]
   real(c_double), parameter :: xyz(3, 6) = reshape([ &
      & 0.0_c_double, 0.0_c_double, 0.0_c_double, &
      & 0.0_c_double, 1.43_c_double, 1.107_c_double, &
      & 0.0_c_double, -1.43_c_double, 1.107_c_double, &
      & 0.0_c_double, 0.0_c_double, 5.6_c_double, &
      & 0.0_c_double, 1.43_c_double, 6.707_c_double, &
      & 0.0_c_double, -1.43_c_double, 6.707_c_double], [3, 6])

   type(structure_type) :: mol
   type(d4_model) :: model
   type(rational_damping_param) :: param
   class(damping_param), allocatable :: tmp
   real(c_double), allocatable :: grad(:, :), sigma(:, :)
   real(c_double) :: energy
   character(len=32) :: arg
   integer :: n, warmup_pages, final_pages

   n = 20000
   if (command_argument_count() > 0) then
      call get_command_argument(1, arg)
      read (arg, *) n
   end if
   n = max(n, 1)

   call get_rational_damping("pbe", tmp)
   if (.not.allocated(tmp)) then
      write (*, '(a)') "could not load the pbe parameters"
      error stop 1
   end if
   select type (tmp)
   type is (rational_damping_param)
      param = tmp
   end select

   allocate (grad(3, size(numbers)), sigma(3, 3))

   call evaluate(100)
   warmup_pages = resident_pages()
   call evaluate(n)
   final_pages = resident_pages()

   write (*, '(a,i0)') "iterations       : ", n
   write (*, '(a,i0)') "rss after warmup : ", warmup_pages
   write (*, '(a,i0)') "rss at the end   : ", final_pages
   write (*, '(a,es22.15,a)') "energy           : ", energy, " Eh"

contains

!> Evaluate the dispersion correction `count` times
subroutine evaluate(count)
   integer, intent(in) :: count
   integer :: i
   do i = 1, count
      call new(mol, numbers, xyz)
      call new_d4_model(model, mol)
      call get_dispersion(mol, model, param, realspace_cutoff(), energy, &
         & grad, sigma)
   end do
end subroutine evaluate

!> Resident set size of this process in pages, negative if unavailable
integer function resident_pages() result(pages)
   integer :: unit, ios, size_pages
   pages = -1
   open (newunit=unit, file="/proc/self/statm", status="old", action="read", &
      & iostat=ios)
   if (ios /= 0) return
   read (unit, *, iostat=ios) size_pages, pages
   close (unit)
   if (ios /= 0) pages = -1
end function resident_pages

end program test_dftd4_leak
