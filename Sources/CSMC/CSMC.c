#include "CSMC.h"
#include <string.h>

kern_return_t csmc_call(io_connect_t conn, const SMCKeyData_t *input, SMCKeyData_t *output) {
    size_t inputSize = sizeof(SMCKeyData_t);
    size_t outputSize = sizeof(SMCKeyData_t);
    memset(output, 0, outputSize);
    return IOConnectCallStructMethod(
        conn,
        KERNEL_INDEX_SMC,
        input,
        inputSize,
        output,
        &outputSize
    );
}
