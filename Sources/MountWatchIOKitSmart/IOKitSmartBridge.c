#include "IOKitSmartBridge.h"

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/storage/IOMedia.h>
#include <IOKit/storage/IOStorageDeviceCharacteristics.h>
#include <IOKit/storage/ata/ATASMARTLib.h>
#include <IOKit/storage/nvme/NVMeSMARTLibExternal.h>
#include <string.h>

static void copy_product_model_name(io_registry_entry_t entry, char *outModel, size_t outModelCapacity) {
    if (outModel == NULL || outModelCapacity == 0) {
        return;
    }
    outModel[0] = '\0';

    CFTypeRef dictRef = IORegistryEntryCreateCFProperty(
        entry,
        CFSTR(kIOPropertyDeviceCharacteristicsKey),
        kCFAllocatorDefault,
        0
    );
    if (dictRef == NULL) {
        return;
    }

    if (CFGetTypeID(dictRef) == CFDictionaryGetTypeID()) {
        CFDictionaryRef dict = (CFDictionaryRef)dictRef;
        CFTypeRef productRef = CFDictionaryGetValue(dict, CFSTR(kIOPropertyProductNameKey));
        if (productRef != NULL && CFGetTypeID(productRef) == CFStringGetTypeID()) {
            CFStringGetCString((CFStringRef)productRef, outModel, (CFIndex)outModelCapacity, kCFStringEncodingUTF8);
            size_t len = strlen(outModel);
            while (len > 0 && (outModel[len - 1] == ' ' || outModel[len - 1] == '\t')) {
                outModel[len - 1] = '\0';
                len--;
            }
        }
    }
    CFRelease(dictRef);
}

static bool has_true_boolean_property(io_registry_entry_t entry, CFStringRef propertyKey) {
    CFTypeRef prop = IORegistryEntryCreateCFProperty(entry, propertyKey, kCFAllocatorDefault, 0);
    if (prop == NULL) {
        return false;
    }
    bool isTrue = (CFGetTypeID(prop) == CFBooleanGetTypeID()) && CFBooleanGetValue((CFBooleanRef)prop);
    CFRelease(prop);
    return isTrue;
}

static io_service_t find_smart_capable_ancestor(
    const char *wholeDiskBSDName,
    CFStringRef propertyKey,
    char *outModel,
    size_t outModelCapacity
) {
    if (outModel != NULL && outModelCapacity > 0) {
        outModel[0] = '\0';
    }
    if (wholeDiskBSDName == NULL || wholeDiskBSDName[0] == '\0') {
        return IO_OBJECT_NULL;
    }

    CFMutableDictionaryRef matching = IOBSDNameMatching(kIOMainPortDefault, 0, wholeDiskBSDName);
    if (matching == NULL) {
        return IO_OBJECT_NULL;
    }

    io_service_t current = IOServiceGetMatchingService(kIOMainPortDefault, matching);
    if (current == IO_OBJECT_NULL) {
        return IO_OBJECT_NULL;
    }

    for (int depth = 0; depth < 16; depth++) {
        if (has_true_boolean_property(current, propertyKey)) {
            copy_product_model_name(current, outModel, outModelCapacity);
            return current;
        }

        io_registry_entry_t parent = IO_OBJECT_NULL;
        kern_return_t kr = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent);
        IOObjectRelease(current);
        if (kr != KERN_SUCCESS || parent == IO_OBJECT_NULL) {
            return IO_OBJECT_NULL;
        }
        current = parent;
    }

    IOObjectRelease(current);
    return IO_OBJECT_NULL;
}

MWSmartCapability mw_iokit_smart_capability(const char *wholeDiskBSDName) {
    io_service_t nvmeService = find_smart_capable_ancestor(
        wholeDiskBSDName,
        CFSTR(kIOPropertyNVMeSMARTCapableKey),
        NULL,
        0
    );
    if (nvmeService != IO_OBJECT_NULL) {
        IOObjectRelease(nvmeService);
        return MW_SMART_CAPABILITY_NVME;
    }

    io_service_t ataService = find_smart_capable_ancestor(
        wholeDiskBSDName,
        CFSTR(kIOPropertySMARTCapableKey),
        NULL,
        0
    );
    if (ataService != IO_OBJECT_NULL) {
        IOObjectRelease(ataService);
        return MW_SMART_CAPABILITY_ATA;
    }

    return MW_SMART_CAPABILITY_NONE;
}

int mw_iokit_read_nvme_smart(
    const char *wholeDiskBSDName,
    uint8_t outRaw512[512],
    char *outModel,
    size_t outModelCapacity
) {
    if (outRaw512 == NULL) {
        return -1;
    }
    memset(outRaw512, 0, 512);

    io_service_t service = find_smart_capable_ancestor(
        wholeDiskBSDName,
        CFSTR(kIOPropertyNVMeSMARTCapableKey),
        outModel,
        outModelCapacity
    );
    if (service == IO_OBJECT_NULL) {
        return -1;
    }

    IOCFPlugInInterface **plugIn = NULL;
    SInt32 score = 0;
    IOReturn kr = IOCreatePlugInInterfaceForService(
        service,
        kIONVMeSMARTUserClientTypeID,
        kIOCFPlugInInterfaceID,
        &plugIn,
        &score
    );
    if (kr != kIOReturnSuccess || plugIn == NULL) {
        IOObjectRelease(service);
        return (int)(kr != kIOReturnSuccess ? kr : -2);
    }

    IONVMeSMARTInterface **smartIf = NULL;
    HRESULT hr = (*plugIn)->QueryInterface(
        plugIn,
        CFUUIDGetUUIDBytes(kIONVMeSMARTInterfaceID),
        (LPVOID *)&smartIf
    );
    if (hr != S_OK || smartIf == NULL) {
        IODestroyPlugInInterface(plugIn);
        IOObjectRelease(service);
        return -3;
    }

    NVMeSMARTData nvmeData;
    memset(&nvmeData, 0, sizeof(nvmeData));
    IOReturn readResult = (*smartIf)->SMARTReadData(smartIf, &nvmeData);
    if (readResult == kIOReturnSuccess) {
        memcpy(outRaw512, &nvmeData, sizeof(nvmeData) <= 512 ? sizeof(nvmeData) : 512);
    }

    (*smartIf)->Release(smartIf);
    IODestroyPlugInInterface(plugIn);
    IOObjectRelease(service);
    return (int)readResult;
}

int mw_iokit_read_ata_smart(
    const char *wholeDiskBSDName,
    uint8_t outRaw512[512],
    uint8_t outThresholds512[512],
    bool *outHasThresholds,
    bool *outExceededThreshold,
    char *outModel,
    size_t outModelCapacity
) {
    if (outRaw512 == NULL) {
        return -1;
    }
    memset(outRaw512, 0, 512);
    if (outThresholds512 != NULL) {
        memset(outThresholds512, 0, 512);
    }
    if (outHasThresholds != NULL) {
        *outHasThresholds = false;
    }
    if (outExceededThreshold != NULL) {
        *outExceededThreshold = false;
    }

    io_service_t service = find_smart_capable_ancestor(
        wholeDiskBSDName,
        CFSTR(kIOPropertySMARTCapableKey),
        outModel,
        outModelCapacity
    );
    if (service == IO_OBJECT_NULL) {
        return -1;
    }

    IOCFPlugInInterface **plugIn = NULL;
    SInt32 score = 0;
    IOReturn kr = IOCreatePlugInInterfaceForService(
        service,
        kIOATASMARTUserClientTypeID,
        kIOCFPlugInInterfaceID,
        &plugIn,
        &score
    );
    if (kr != kIOReturnSuccess || plugIn == NULL) {
        IOObjectRelease(service);
        return (int)(kr != kIOReturnSuccess ? kr : -2);
    }

    IOATASMARTInterface **smartIf = NULL;
    HRESULT hr = (*plugIn)->QueryInterface(
        plugIn,
        CFUUIDGetUUIDBytes(kIOATASMARTInterfaceID),
        (LPVOID *)&smartIf
    );
    if (hr != S_OK || smartIf == NULL) {
        IODestroyPlugInInterface(plugIn);
        IOObjectRelease(service);
        return -3;
    }

    (void)(*smartIf)->SMARTEnableDisableOperations(smartIf, true);

    Boolean exceeded = false;
    if ((*smartIf)->SMARTReturnStatus(smartIf, &exceeded) == kIOReturnSuccess) {
        if (outExceededThreshold != NULL) {
            *outExceededThreshold = (exceeded != false);
        }
    }

    ATASMARTData ataData;
    memset(&ataData, 0, sizeof(ataData));
    IOReturn readResult = (*smartIf)->SMARTReadData(smartIf, &ataData);
    if (readResult == kIOReturnSuccess) {
        memcpy(outRaw512, &ataData, sizeof(ataData) <= 512 ? sizeof(ataData) : 512);

        if (outThresholds512 != NULL) {
            ATASMARTDataThresholds thresholdsData;
            memset(&thresholdsData, 0, sizeof(thresholdsData));
            if ((*smartIf)->SMARTReadDataThresholds(smartIf, &thresholdsData) == kIOReturnSuccess) {
                memcpy(outThresholds512, &thresholdsData, sizeof(thresholdsData) <= 512 ? sizeof(thresholdsData) : 512);
                if (outHasThresholds != NULL) {
                    *outHasThresholds = true;
                }
            }
        }
    }

    (*smartIf)->Release(smartIf);
    IODestroyPlugInInterface(plugIn);
    IOObjectRelease(service);
    return (int)readResult;
}
