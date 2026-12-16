#ifndef MOUNTWATCH_IOKIT_SMART_BRIDGE_H
#define MOUNTWATCH_IOKIT_SMART_BRIDGE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef enum {
    MW_SMART_CAPABILITY_NONE = 0,
    MW_SMART_CAPABILITY_NVME = 1,
    MW_SMART_CAPABILITY_ATA  = 2
} MWSmartCapability;

MWSmartCapability mw_iokit_smart_capability(const char *wholeDiskBSDName);

int mw_iokit_read_nvme_smart(
    const char *wholeDiskBSDName,
    uint8_t outRaw512[512],
    char *outModel,
    size_t outModelCapacity
);

int mw_iokit_read_ata_smart(
    const char *wholeDiskBSDName,
    uint8_t outRaw512[512],
    uint8_t outThresholds512[512],
    bool *outHasThresholds,
    bool *outExceededThreshold,
    char *outModel,
    size_t outModelCapacity
);

#endif
