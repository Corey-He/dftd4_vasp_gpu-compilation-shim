!> Test program for the NVHPC shim of the GCC built dftd4 library.
!>
!> It is compiled with nvfortran against the shim module `dftd4` and uses the
!> very same call sequence as VASP (`src/subdftd4.F`).  The results are written
!> to a file so that they can be compared with the plain C API and with the
!> dftd4 command line interface.
program test_dftd4_shim
   use, intrinsic :: iso_c_binding
   use dftd4, only : structure_type, d4_model, realspace_cutoff, damping_param, &
      & rational_damping_param, new, new_d4_model, get_dispersion, &
      & get_rational_damping, get_dftd4_version
   implicit none

   !> Conversion factor from bohr to Angstrom (as used by mctc-lib)
   real(c_double), parameter :: autoaa = 0.529177210903_c_double

   !> Number of test systems
   integer, parameter :: ncase = 2

   !> Atomic numbers of the test systems (water dimer)
   integer, parameter :: numbers(6) = [8, 1, 1, 8, 1, 1]

   !> Water dimer in the gas phase
   real(c_double), parameter :: cluster_xyz(3, 6) = reshape([ &
      & 0.0_c_double, 0.0_c_double, 0.0_c_double, &
      & 0.0_c_double, 1.43_c_double, 1.107_c_double, &
      & 0.0_c_double, -1.43_c_double, 1.107_c_double, &
      & 0.0_c_double, 0.0_c_double, 5.6_c_double, &
      & 0.0_c_double, 1.43_c_double, 6.707_c_double, &
      & 0.0_c_double, -1.43_c_double, 6.707_c_double], [3, 6])

   !> The very same water dimer placed inside a cubic cell
   real(c_double), parameter :: periodic_xyz(3, 6) = reshape([ &
      & 2.0_c_double, 2.0_c_double, 2.0_c_double, &
      & 2.0_c_double, 3.43_c_double, 3.107_c_double, &
      & 2.0_c_double, 0.57_c_double, 3.107_c_double, &
      & 12.0_c_double, 12.0_c_double, 12.0_c_double, &
      & 12.0_c_double, 13.43_c_double, 13.107_c_double, &
      & 12.0_c_double, 10.57_c_double, 13.107_c_double], [3, 6])

   !> Cubic cell of 20 bohr edge length
   real(c_double), parameter :: cell(3, 3) = reshape([ &
      & 20.0_c_double, 0.0_c_double, 0.0_c_double, &
      & 0.0_c_double, 20.0_c_double, 0.0_c_double, &
      & 0.0_c_double, 0.0_c_double, 20.0_c_double], [3, 3])

   character(len=*), parameter :: case_name(ncase) = [character(len=16) :: &
      & "cluster", "periodic"]

   character(len=:), allocatable :: version, prefix
   class(damping_param), allocatable :: param
   type(rational_damping_param) :: params
   type(d4_model) :: model
   type(structure_type) :: struct
   real(c_double), allocatable :: forces(:, :), stress(:, :)
   real(c_double) :: energy
   integer :: icase, unit

   call get_arguments(prefix)

   call get_dftd4_version(string=version)
   write (*, '(a)') "[nvfortran] dftd4 version reported by the shim: "//version

   ! ------------------------------------------------------------------
   ! damping parameters, exactly like VASP's vdw_reader/default_settings
   ! ------------------------------------------------------------------
   call get_rational_damping("pbe", param)
   if (.not.allocated(param)) then
      write (*, '(a)') "[nvfortran] could not find pbe parameters"
      error stop 1
   end if
   select type (param)
   type is (rational_damping_param)
      params = param
   class default
      write (*, '(a)') "[nvfortran] unexpected damping parameter type"
      error stop 1
   end select
   write (*, '(a,6f12.6)') "[nvfortran] pbe-D4 parameters: ", &
      & params%s6, params%s8, params%s9, params%a1, params%a2, params%alp

   call get_rational_damping("this-functional-does-not-exist", param)
   if (allocated(param)) then
      write (*, '(a)') "[nvfortran] unknown functional was accepted"
      error stop 1
   end if

   ! ------------------------------------------------------------------
   ! dispersion energy, gradient and virial of the test systems
   ! ------------------------------------------------------------------
   open (newunit=unit, file=trim(prefix)//".bohr", action="write")
   call write_geometry(unit, case_name(1), numbers, cluster_xyz)
   call write_geometry(unit, case_name(2), numbers, periodic_xyz, cell)
   close (unit)

   open (newunit=unit, file=trim(prefix)//"_shim.dat", action="write")
   do icase = 1, ncase
      select case (icase)
      case (1)
         struct = make_structure(numbers, cluster_xyz)
         call write_gen(trim(prefix)//"_cluster.gen", case_name(1), numbers, &
            & cluster_xyz)
      case (2)
         struct = make_structure(numbers, periodic_xyz, cell)
         call write_gen(trim(prefix)//"_periodic.gen", case_name(2), numbers, &
            & periodic_xyz, cell)
      end select

      allocate (forces(3, size(numbers)), stress(3, 3))

      ! this is the call sequence of VASP's vdw_forces_d4
      call new_d4_model(model, struct)
      call get_dispersion(struct, model, params, realspace_cutoff(), energy, &
         & forces, stress)

      write (*, '(a,a,a,es20.13,a)') "[nvfortran] ", trim(case_name(icase)), &
         & " dispersion energy: ", energy, " Eh"

      write (unit, '(a,1x,es25.17)', advance="no") trim(case_name(icase)), energy
      write (unit, '(*(1x,es25.17))') reshape(forces, [3*size(numbers)]), &
         & reshape(stress, [9])

      deallocate (forces, stress)
   end do
   close (unit)

   write (*, '(a)') "[nvfortran] results written to "//trim(prefix)// &
      & "_shim.dat"

contains

!> Structure constructor mirroring VASP's convert_structure_to_dftd4
function make_structure(num, xyz, lattice) result(mol)
   integer, intent(in) :: num(:)
   real(c_double), intent(in) :: xyz(:, :)
   real(c_double), intent(in), optional :: lattice(:, :)
   type(structure_type) :: mol

   if (present(lattice)) then
      call new(mol, num, xyz, lattice=lattice)
   else
      call new(mol, num, xyz)
   end if

end function make_structure

!> Command line argument handling (only a file prefix is supported)
subroutine get_arguments(name)
   character(len=:), allocatable, intent(out) :: name
   character(len=256) :: arg
   integer :: nargs

   nargs = command_argument_count()
   name = "test_dftd4_shim"
   if (nargs > 0) then
      call get_command_argument(1, arg)
      name = trim(arg)
   end if

end subroutine get_arguments

!> Write a structure in the simple token format used by the C reference
subroutine write_geometry(unit, name, num, xyz, lattice)
   integer, intent(in) :: unit
   character(len=*), intent(in) :: name
   integer, intent(in) :: num(:)
   real(c_double), intent(in) :: xyz(:, :)
   real(c_double), intent(in), optional :: lattice(:, :)

   integer :: iat, per

   per = 0
   if (present(lattice)) per = 1

   write (unit, '(a,1x,i0,1x,i0)') trim(name), size(num), per
   do iat = 1, size(num)
      write (unit, '(i0,3(1x,es26.17))') num(iat), xyz(:, iat)
   end do
   if (per == 1) then
      do iat = 1, 3
         write (unit, '(3(1x,es26.17))') lattice(:, iat)
      end do
   end if

end subroutine write_geometry

!> Write a structure in the DFTB gen format (coordinates in Angstrom) so
!> that the dftd4 command line interface can be used as reference
subroutine write_gen(file, name, num, xyz, lattice)
   character(len=*), intent(in) :: file
   character(len=*), intent(in) :: name
   integer, intent(in) :: num(:)
   real(c_double), intent(in) :: xyz(:, :)
   real(c_double), intent(in), optional :: lattice(:, :)

   integer :: iat, unit
   character(len=2) :: symbols(size(num))
   character(len=1) :: variant

   variant = "C"
   if (present(lattice)) variant = "S"

   do iat = 1, size(num)
      symbols(iat) = element_symbol(num(iat))
   end do

   open (newunit=unit, file=file, action="write")
   write (unit, '(i0,1x,a)') size(num), variant
   write (unit, '(*(a,1x))') (trim(symbols(iat)), iat=1, size(num))
   ! gen format: atom index, species index, cartesian coordinates
   do iat = 1, size(num)
      write (unit, '(i0,1x,i0,3(1x,f22.15))') iat, element_index(num, num(iat)), &
         & xyz(:, iat)*autoaa
   end do
   if (present(lattice)) then
      write (unit, '(3(1x,f22.15))') 0.0_c_double, 0.0_c_double, 0.0_c_double
      do iat = 1, 3
         write (unit, '(3(1x,f22.15))') lattice(:, iat)*autoaa
      end do
   end if
   close (unit)

   write (*, '(a)') "[nvfortran] reference geometry written to "//trim(file)

end subroutine write_gen

!> Index of an atomic number inside a list of atomic numbers
integer function element_index(num, z)
   integer, intent(in) :: num(:), z
   integer :: i
   element_index = 0
   do i = 1, size(num)
      if (num(i) == z) then
         element_index = i
         return
      end if
   end do
end function element_index

!> Element symbol of the (few) elements used in this test
character(len=2) function element_symbol(z)
   integer, intent(in) :: z
   select case (z)
   case (1)
      element_symbol = "H"
   case (6)
      element_symbol = "C"
   case (7)
      element_symbol = "N"
   case (8)
      element_symbol = "O"
   case default
      element_symbol = "Xx"
   end select
end function element_symbol

end program test_dftd4_shim
