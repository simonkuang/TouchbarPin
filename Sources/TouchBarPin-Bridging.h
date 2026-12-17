#import <IOKit/hidsystem/IOHIDEventSystemClient.h>
#import <IOKit/hidsystem/IOHIDServiceClient.h>
#import <IOKit/IOMessage.h>
static const uint32_t TBPoweredOn = kIOMessageDeviceHasPoweredOn;
static const uint32_t TBPropertyChange = kIOMessageServicePropertyChange;
static const uint32_t TBTerminated = kIOMessageServiceIsTerminated;
