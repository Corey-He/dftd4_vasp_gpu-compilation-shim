/* Reference calculation for the NVHPC shim test.
 *
 * This program is compiled with gcc, reads the same test systems as the
 * nvfortran test program and evaluates the dispersion with the plain C API of
 * the GCC built dftd4 library.  The results are written to a file with the
 * same layout as the results of the nvfortran test so that both can be
 * compared numerically.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "dftd4.h"

#define MAX_ATOMS 64

static void
abort_with_error(dftd4_error error, const char *message)
{
    char buffer[512] = {0};
    if (error && dftd4_check_error(error)) {
        dftd4_get_error(error, buffer, NULL);
    }
    fprintf(stderr, "[gcc] %s%s%s\n", message, buffer[0] ? ": " : "", buffer);
    exit(1);
}

int
main(int argc, char **argv)
{
    char prefix[512] = "test_dftd4_shim";
    char input[600], output[600];
    char label[64];
    char method[] = "pbe";
    int numbers[MAX_ATOMS];
    double xyz[3 * MAX_ATOMS];
    double lattice[9];
    double gradient[3 * MAX_ATOMS], sigma[9];
    double energy;
    int natoms, periodic, iat, icase, version;
    FILE *geo, *res;

    if (argc > 1) {
        snprintf(prefix, sizeof(prefix), "%s", argv[1]);
    }
    snprintf(input, sizeof(input), "%s.bohr", prefix);
    snprintf(output, sizeof(output), "%s_capi.dat", prefix);

    version = dftd4_get_version();
    if (version <= 0) {
        fprintf(stderr, "[gcc] could not query the library version\n");
        return 1;
    }
    printf("[gcc] dftd4 C API version code: %d\n", version);

    geo = fopen(input, "r");
    if (!geo) {
        fprintf(stderr, "[gcc] could not open %s\n", input);
        return 1;
    }
    res = fopen(output, "w");
    if (!res) {
        fprintf(stderr, "[gcc] could not open %s\n", output);
        fclose(geo);
        return 1;
    }

    icase = 0;
    while (fscanf(geo, "%63s %d %d", label, &natoms, &periodic) == 3) {
        dftd4_error error = dftd4_new_error();
        dftd4_structure mol;
        dftd4_model model;
        dftd4_param param;

        icase += 1;
        if (natoms < 1 || natoms > MAX_ATOMS) {
            fprintf(stderr, "[gcc] unsupported number of atoms: %d\n", natoms);
            return 1;
        }
        memset(xyz, 0, sizeof(xyz));
        for (iat = 0; iat < natoms; iat++) {
            if (fscanf(geo, "%d %lf %lf %lf", &numbers[iat], &xyz[3 * iat],
                       &xyz[3 * iat + 1], &xyz[3 * iat + 2]) != 4) {
                fprintf(stderr, "[gcc] could not read coordinates\n");
                return 1;
            }
        }
        if (periodic) {
            for (iat = 0; iat < 3; iat++) {
                if (fscanf(geo, "%lf %lf %lf", &lattice[3 * iat],
                           &lattice[3 * iat + 1], &lattice[3 * iat + 2]) != 3) {
                    fprintf(stderr, "[gcc] could not read lattice vectors\n");
                    return 1;
                }
            }
        } else {
            memset(lattice, 0, sizeof(lattice));
        }

        mol = dftd4_new_structure(error, natoms, numbers, xyz, NULL,
                                  periodic ? lattice : NULL, NULL);
        if (dftd4_check_error(error) || !mol) {
            abort_with_error(error, "could not create the structure");
        }

        model = dftd4_new_d4_model(error, mol);
        if (dftd4_check_error(error) || !model) {
            abort_with_error(error, "could not create the dispersion model");
        }

        param = dftd4_load_rational_damping(error, method, true);
        if (dftd4_check_error(error) || !param) {
            abort_with_error(error, "could not load the pbe parameters");
        }

        dftd4_get_dispersion(error, mol, model, param, &energy, gradient, sigma);
        if (dftd4_check_error(error)) {
            abort_with_error(error, "dispersion evaluation failed");
        }

        printf("[gcc] %-16s dispersion energy: %20.13E Eh\n", label, energy);

        fprintf(res, "%s %25.17E", label, energy);
        for (iat = 0; iat < 3 * natoms; iat++) {
            fprintf(res, " %25.17E", gradient[iat]);
        }
        for (iat = 0; iat < 9; iat++) {
            fprintf(res, " %25.17E", sigma[iat]);
        }
        fprintf(res, "\n");

        dftd4_delete_param(&param);
        dftd4_delete_model(&model);
        dftd4_delete_structure(&mol);
        dftd4_delete_error(&error);
    }

    if (icase == 0) {
        fprintf(stderr, "[gcc] no test system found in %s\n", input);
        return 1;
    }

    fclose(res);
    fclose(geo);

    printf("[gcc] results written to %s\n", output);
    return 0;
}
