!> NVHPC (nvfortran) shim for a GCC/gfortran built DFT-D4 library
!>
!> This module is compiled with **nvfortran** and provides the small part of
!> the dftd4 Fortran API that VASP (see `src/subdftd4.F`, `-DDFTD4`) uses.
!> Fortran module files are compiler specific, therefore the module files of
!> a gcc/gfortran build of dftd4 cannot be read by nvfortran.  All calls are
!> forwarded to the library through its plain C API (`include/dftd4.h`),
!> which is a stable, compiler independent ABI.
!>
!> Usage from a NVHPC compile is identical to the upstream interface:
!>
!>```fortran
!>use dftd4, only : structure_type, d4_model, realspace_cutoff, new, &
!>   & new_d4_model, get_dispersion, rational_damping_param, get_rational_damping
!>```
!>
!> Notes
!> - The C API always uses the default realspace cutoffs (cn = 30, disp2 = 60,
!>   disp3 = 40 bohr), which is exactly what `realspace_cutoff()` provides,
!>   so the cutoff argument of `get_dispersion` is accepted but not used.
!> - Only rational (Becke-Johnson) damping parameters are supported.
!> - All library objects (structure, model, damping parameters) are created
!>   and destroyed inside a single call, hence no C pointer is stored in the
!>   derived types.  They can be copied, assigned and passed around freely.
module dftd4
   use, intrinsic :: iso_c_binding
   use, intrinsic :: iso_fortran_env, only : error_unit
   implicit none
   private

   public :: structure_type, new
   public :: d4_model, new_d4_model
   public :: damping_param, rational_damping_param, get_rational_damping
   public :: realspace_cutoff
   public :: get_dispersion
   public :: get_dftd4_version

   !> Base class of all damping parameters (kept abstract, like upstream)
   type, abstract :: damping_param
   end type damping_param

   !> Rational (Becke-Johnson) damping parameters
   type, extends(damping_param) :: rational_damping_param
      !> Scaling of the two-body term
      real(c_double) :: s6 = 1.0_c_double
      !> Scaling of the three-body term
      real(c_double) :: s8 = 0.0_c_double
      !> Scaling of the ATM term
      real(c_double) :: s9 = 1.0_c_double
      !> Damping radius of the two-body term
      real(c_double) :: a1 = 0.0_c_double
      !> Damping radius of the three-body term
      real(c_double) :: a2 = 0.0_c_double
      !> Exponent of the zero damping function
      real(c_double) :: alp = 16.0_c_double
   end type rational_damping_param

   !> Molecular structure data (all quantities in bohr)
   !>
   !> The data is kept on the Fortran side, the library representation is
   !> created and destroyed for each calculation.
   type :: structure_type
      !> Atomic numbers
      integer(c_int), allocatable :: num(:)
      !> Cartesian coordinates
      real(c_double), allocatable :: xyz(:, :)
      !> Lattice parameters
      real(c_double), allocatable :: lattice(:, :)
      !> Periodic directions
      logical, allocatable :: periodic(:)
      !> Total charge
      real(c_double) :: charge = 0.0_c_double
   end type structure_type

   !> Dispersion model data
   type :: d4_model
      !> Custom scaling parameters are requested
      logical :: custom = .false.
      !> Charge scaling height
      real(c_double) :: ga = 0.0_c_double
      !> Charge scaling steepness
      real(c_double) :: gc = 0.0_c_double
      !> Weighting factor for the coordination number interpolation
      real(c_double) :: wf = 0.0_c_double
   end type d4_model

   !> Collection of real space cutoffs (defaults of the dftd4 library)
   type :: realspace_cutoff
      !> Coordination number cutoff
      real(c_double) :: cn = 30.0_c_double
      !> Two-body interaction cutoff
      real(c_double) :: disp2 = 60.0_c_double
      !> Three-body interaction cutoff
      real(c_double) :: disp3 = 40.0_c_double
   end type realspace_cutoff

   !> Interface to the C API of the gcc/gfortran built dftd4 library
   interface
      function dftd4_get_version_c() &
            & bind(C, name="dftd4_get_version") result(version)
         import :: c_int
         integer(c_int) :: version
      end function dftd4_get_version_c

      function dftd4_new_error_c() &
            & bind(C, name="dftd4_new_error") result(error)
         import :: c_ptr
         type(c_ptr) :: error
      end function dftd4_new_error_c

      function dftd4_check_error_c(error) &
            & bind(C, name="dftd4_check_error") result(status)
         import :: c_ptr, c_int
         type(c_ptr), value :: error
         integer(c_int) :: status
      end function dftd4_check_error_c

      subroutine dftd4_get_error_c(error, buffer, buffersize) &
            & bind(C, name="dftd4_get_error")
         import :: c_ptr, c_char, c_int
         type(c_ptr), value :: error
         character(kind=c_char) :: buffer(*)
         integer(c_int), intent(in) :: buffersize
      end subroutine dftd4_get_error_c

      subroutine dftd4_delete_error_c(error) &
            & bind(C, name="dftd4_delete_error")
         import :: c_ptr
         type(c_ptr), intent(inout) :: error
      end subroutine dftd4_delete_error_c

      function dftd4_new_structure_c(error, natoms, num, xyz, charge, &
            & lattice, periodic) &
            & bind(C, name="dftd4_new_structure") result(mol)
         import :: c_ptr, c_int, c_double, c_bool
         type(c_ptr), value :: error
         integer(c_int), value :: natoms
         integer(c_int), intent(in) :: num(*)
         real(c_double), intent(in) :: xyz(*)
         real(c_double), intent(in), optional :: charge
         real(c_double), intent(in), optional :: lattice(*)
         logical(c_bool), intent(in), optional :: periodic(*)
         type(c_ptr) :: mol
      end function dftd4_new_structure_c

      subroutine dftd4_delete_structure_c(mol) &
            & bind(C, name="dftd4_delete_structure")
         import :: c_ptr
         type(c_ptr), intent(inout) :: mol
      end subroutine dftd4_delete_structure_c

      function dftd4_new_d4_model_c(error, mol) &
            & bind(C, name="dftd4_new_d4_model") result(disp)
         import :: c_ptr
         type(c_ptr), value :: error
         type(c_ptr), value :: mol
         type(c_ptr) :: disp
      end function dftd4_new_d4_model_c

      function dftd4_custom_d4_model_c(error, mol, ga, gc, wf) &
            & bind(C, name="dftd4_custom_d4_model") result(disp)
         import :: c_ptr, c_double
         type(c_ptr), value :: error
         type(c_ptr), value :: mol
         real(c_double), value, intent(in) :: ga
         real(c_double), value, intent(in) :: gc
         real(c_double), value, intent(in) :: wf
         type(c_ptr) :: disp
      end function dftd4_custom_d4_model_c

      subroutine dftd4_delete_model_c(disp) &
            & bind(C, name="dftd4_delete_model")
         import :: c_ptr
         type(c_ptr), intent(inout) :: disp
      end subroutine dftd4_delete_model_c

      function dftd4_new_rational_damping_c(error, s6, s8, s9, a1, a2, alp) &
            & bind(C, name="dftd4_new_rational_damping") result(param)
         import :: c_ptr, c_double
         type(c_ptr), value :: error
         real(c_double), value, intent(in) :: s6
         real(c_double), value, intent(in) :: s8
         real(c_double), value, intent(in) :: s9
         real(c_double), value, intent(in) :: a1
         real(c_double), value, intent(in) :: a2
         real(c_double), value, intent(in) :: alp
         type(c_ptr) :: param
      end function dftd4_new_rational_damping_c

      subroutine dftd4_delete_param_c(param) &
            & bind(C, name="dftd4_delete_param")
         import :: c_ptr
         type(c_ptr), intent(inout) :: param
      end subroutine dftd4_delete_param_c

      subroutine dftd4_get_dispersion_c(error, mol, disp, param, energy, &
            & gradient, sigma) bind(C, name="dftd4_get_dispersion")
         import :: c_ptr, c_double
         type(c_ptr), value :: error
         type(c_ptr), value :: mol
         type(c_ptr), value :: disp
         type(c_ptr), value :: param
         real(c_double), intent(out) :: energy
         real(c_double), intent(out) :: gradient(*)
         real(c_double), intent(out) :: sigma(*)
      end subroutine dftd4_get_dispersion_c

      !> Helper compiled with gfortran (it uses the Fortran API of the
      !> gcc/gfortran build to look up damping parameters by functional name)
      subroutine dftd4_bridge_get_rational_damping(method, atm, found, &
            & s6, s8, s9, a1, a2, alp) &
            & bind(C, name="dftd4_bridge_get_rational_damping")
         import :: c_char, c_int, c_double
         character(kind=c_char), intent(in) :: method(*)
         integer(c_int), value, intent(in) :: atm
         integer(c_int), intent(out) :: found
         real(c_double), intent(out) :: s6
         real(c_double), intent(out) :: s8
         real(c_double), intent(out) :: s9
         real(c_double), intent(out) :: a1
         real(c_double), intent(out) :: a2
         real(c_double), intent(out) :: alp
      end subroutine dftd4_bridge_get_rational_damping
   end interface

contains

!> Create new molecular structure data (quantities in bohr)
subroutine new(self, num, xyz, charge, uhf, lattice, periodic)

   !> Instance of the structure representation
   type(structure_type), intent(out) :: self

   !> Atomic numbers
   integer, intent(in) :: num(:)

   !> Cartesian coordinates
   real(c_double), intent(in) :: xyz(:, :)

   !> Total charge
   real(c_double), intent(in), optional :: charge

   !> Number of unpaired electrons (accepted for compatibility, unused)
   integer, intent(in), optional :: uhf

   !> Lattice parameters
   real(c_double), intent(in), optional :: lattice(:, :)

   !> Periodic directions
   logical, intent(in), optional :: periodic(:)

   if (size(xyz, 1) /= 3) then
      call shim_error("new: coordinates must be given as (3, nat) array")
   end if
   if (size(num, 1) /= size(xyz, 2)) then
      call shim_error("new: number of atomic numbers does not match coordinates")
   end if

   self%num = num
   self%xyz = xyz
   self%charge = 0.0_c_double
   if (present(charge)) then
      self%charge = charge
   end if
   ! `uhf` is accepted for interface compatibility with mctc-lib, the
   ! dispersion model does not depend on the spin multiplicity

   if (present(lattice)) then
      if (any(shape(lattice) /= [3, 3])) then
         call shim_error("new: lattice must be a 3x3 matrix")
      end if
      self%lattice = lattice
      if (present(periodic)) then
         if (size(periodic) /= 3) then
            call shim_error("new: periodic must have 3 entries")
         end if
         self%periodic = periodic
      else
         ! A lattice without explicit periodic directions is fully periodic
         self%periodic = [.true., .true., .true.]
      end if
   else
      if (present(periodic)) then
         self%periodic = periodic
      else
         self%periodic = [.false.]
      end if
   end if

end subroutine new

!> Create a new D4 dispersion model for a molecular structure
subroutine new_d4_model(self, mol, ga, gc, wf)

   !> Instance of the dispersion model
   type(d4_model), intent(out) :: self

   !> Molecular structure data (only needed for the element composition,
   !> the library object is created when the dispersion is evaluated)
   type(structure_type), intent(in) :: mol

   !> Charge scaling height
   real(c_double), intent(in), optional :: ga

   !> Charge scaling steepness
   real(c_double), intent(in), optional :: gc

   !> Weighting factor for coordination number interpolation
   real(c_double), intent(in), optional :: wf

   if (size(mol%num, 1) == 0) then
      call shim_error("new_d4_model: molecular structure is empty")
   end if

   self%custom = .false.
   self%ga = 0.0_c_double
   self%gc = 0.0_c_double
   self%wf = 0.0_c_double

   if (present(ga) .or. present(gc) .or. present(wf)) then
      if (.not.(present(ga) .and. present(gc) .and. present(wf))) then
         call shim_error("new_d4_model: ga, gc and wf must be set together")
      end if
      self%custom = .true.
      self%ga = ga
      self%gc = gc
      self%wf = wf
   end if

end subroutine new_d4_model

!> Retrieve rational damping parameters from the library for a functional
subroutine get_rational_damping(method, param, s9)

   !> Name of the functional (as used by dftd4)
   character(len=*), intent(in) :: method

   !> Damping parameters, unallocated if the functional is not supported
   class(damping_param), allocatable, intent(out) :: param

   !> Scaling of the ATM term
   real(c_double), intent(in), optional :: s9

   integer(c_int) :: found, atm
   real(c_double) :: s6, s8, s9_, a1, a2, alp
   character(len=:), allocatable :: name

   name = trim(method) // c_null_char
   atm = 1_c_int
   if (present(s9)) then
      if (s9 == 0.0_c_double) atm = 0_c_int
   end if

   call dftd4_bridge_get_rational_damping(name, atm, found, s6, s8, s9_, &
      & a1, a2, alp)

   if (found /= 0_c_int) then
      allocate (param, source=rational_damping_param( &
         & s6=s6, s8=s8, s9=s9_, a1=a1, a2=a2, alp=alp))
   end if

end subroutine get_rational_damping

!> Evaluate the dispersion energy and its derivatives
subroutine get_dispersion(mol, disp, param, cutoff, energy, gradient, sigma)

   !> Molecular structure data
   type(structure_type), intent(in) :: mol

   !> Dispersion model
   type(d4_model), intent(in) :: disp

   !> Damping parameters
   class(damping_param), intent(in) :: param

   !> Realspace cutoffs (the C API uses the library defaults, which is
   !> exactly what `realspace_cutoff()` provides)
   type(realspace_cutoff), intent(in) :: cutoff

   !> Dispersion energy
   real(c_double), intent(out) :: energy

   !> Dispersion gradient
   real(c_double), intent(out), contiguous, optional :: gradient(:, :)

   !> Dispersion virial
   real(c_double), intent(out), contiguous, optional :: sigma(:, :)

   type(c_ptr) :: error, struc, model, para
   real(c_double), allocatable :: grad(:, :), virial(:, :)
   real(c_double) :: s6, s8, s9, a1, a2, alp
   integer :: nat

   nat = size(mol%num)

   if (present(gradient)) then
      if (any(shape(gradient) /= [3, nat])) then
         call shim_error("get_dispersion: gradient must be a (3, nat) array")
      end if
   end if
   if (present(sigma)) then
      if (any(shape(sigma) /= [3, 3])) then
         call shim_error("get_dispersion: sigma must be a (3, 3) array")
      end if
   end if

   select type (param)
   type is (rational_damping_param)
      s6 = param%s6
      s8 = param%s8
      s9 = param%s9
      a1 = param%a1
      a2 = param%a2
      alp = param%alp
   class default
      call shim_error("get_dispersion: only rational damping parameters are supported")
   end select

   error = dftd4_new_error_c()
   struc = new_library_structure(error, mol)
   if (disp%custom) then
      model = dftd4_custom_d4_model_c(error, struc, disp%ga, disp%gc, disp%wf)
   else
      model = dftd4_new_d4_model_c(error, struc)
   end if
   para = dftd4_new_rational_damping_c(error, s6, s8, s9, a1, a2, alp)

   if (present(gradient)) then
      if (present(sigma)) then
         call dftd4_get_dispersion_c(error, struc, model, para, energy, &
            & gradient, sigma)
      else
         allocate (virial(3, 3))
         call dftd4_get_dispersion_c(error, struc, model, para, energy, &
            & gradient, virial)
      end if
   else
      allocate (grad(3, nat))
      if (present(sigma)) then
         call dftd4_get_dispersion_c(error, struc, model, para, energy, &
            & grad, sigma)
      else
         allocate (virial(3, 3))
         call dftd4_get_dispersion_c(error, struc, model, para, energy, &
            & grad, virial)
      end if
   end if

   call check_error(error)
   call dftd4_delete_param_c(para)
   call dftd4_delete_model_c(model)
   call dftd4_delete_structure_c(struc)

end subroutine get_dispersion

!> Getter function to retrieve dftd4 version
subroutine get_dftd4_version(major, minor, patch, string)

   !> Major version number of the dftd4 version
   integer, intent(out), optional :: major

   !> Minor version number of the dftd4 version
   integer, intent(out), optional :: minor

   !> Patch version number of the dftd4 version
   integer, intent(out), optional :: patch

   !> String representation of the dftd4 version
   character(len=:), allocatable, intent(out), optional :: string

   integer :: version, imajor, iminor, ipatch
   character(len=64) :: buffer

   ! the version is encoded as major * 10000 + minor * 100 + patch
   version = int(dftd4_get_version_c())
   imajor = version/10000
   iminor = mod(version/100, 100)
   ipatch = mod(version, 100)

   if (present(major)) major = imajor
   if (present(minor)) minor = iminor
   if (present(patch)) patch = ipatch
   if (present(string)) then
      ! an internal write into a deferred length character is not supported
      ! by every compiler, hence the fixed size buffer
      write (buffer, '(i0, ".", i0, ".", i0)') imajor, iminor, ipatch
      string = trim(buffer)
   end if

end subroutine get_dftd4_version

!> Create the library representation of a molecular structure
function new_library_structure(error, mol) result(struc)
   type(c_ptr), value :: error
   type(structure_type), intent(in) :: mol
   type(c_ptr) :: struc

   logical(c_bool), allocatable :: periodic(:)
   integer :: nat

   nat = size(mol%num)
   if (allocated(mol%lattice)) then
      periodic = c_bool_from_logical(mol%periodic)
      struc = dftd4_new_structure_c(error, int(nat, c_int), mol%num, &
         & mol%xyz, charge=mol%charge, lattice=mol%lattice, &
         & periodic=periodic)
   else
      struc = dftd4_new_structure_c(error, int(nat, c_int), mol%num, mol%xyz, &
         & charge=mol%charge)
   end if

end function new_library_structure

!> Convert logical array to C99 bool array
function c_bool_from_logical(input) result(output)
   logical, intent(in) :: input(:)
   logical(c_bool), allocatable :: output(:)

   integer :: i

   allocate (output(size(input, 1)))
   do i = 1, size(input, 1)
      if (input(i)) then
         output(i) = .true._c_bool
      else
         output(i) = .false._c_bool
      end if
   end do

end function c_bool_from_logical

!> Check the error handle of the library and abort with its message if needed
subroutine check_error(error)
   type(c_ptr), intent(inout) :: error

   character(kind=c_char), allocatable :: buffer(:)
   character(len=:), allocatable :: message
   integer, parameter :: buffer_size = 512
   integer :: i

   if (.not.c_associated(error)) then
      call shim_error("library did not return an error handle")
   end if

   if (dftd4_check_error_c(error) /= 0_c_int) then
      allocate (buffer(buffer_size))
      call dftd4_get_error_c(error, buffer, int(buffer_size, c_int))
      message = ""
      do i = 1, buffer_size
         if (buffer(i) == c_null_char) exit
         message = message // buffer(i)
      end do
      call dftd4_delete_error_c(error)
      call shim_error("DFT-D4 library error: "//message)
   end if

   call dftd4_delete_error_c(error)

end subroutine check_error

!> Report an unrecoverable error in the shim
subroutine shim_error(message)
   character(len=*), intent(in) :: message

   write (error_unit, '(a)') "[dftd4-shim] "//message
   error stop 1

end subroutine shim_error

end module dftd4
