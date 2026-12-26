#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Returns the 80-byte `FSRef` bytes for `url`, or nil if the file doesn't exist.
/// Logic Pro's `Spt2` Apple Event handler reads `'fsrf'` safely on both arm64 and x86_64.
NSData * _Nullable SDLogicFSRefData(NSURL *url);

NS_ASSUME_NONNULL_END
