#import "SDLogicFSRef.h"
#import <CoreServices/CoreServices.h>

NSData * _Nullable SDLogicFSRefData(NSURL *url) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    FSRef ref;
    if (!CFURLGetFSRef((__bridge CFURLRef)url, &ref)) {
        return nil;
    }
    return [NSData dataWithBytes:&ref length:sizeof(ref)];
#pragma clang diagnostic pop
}
